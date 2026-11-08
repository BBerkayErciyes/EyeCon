import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/application/device/paired_device_store.dart';
import 'package:mobile_app/data/db/app_database.dart';
import 'package:mobile_app/data/db/sqlite_device_repository.dart';
import 'package:mobile_app/data/memory/in_memory_device_repository.dart';
import 'package:mobile_app/domain/entities/device_record.dart';
import 'package:mobile_app/domain/ports/device_repository.dart';
import 'package:mobile_app/domain/services/wifi_credentials.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  group('validateWifiCredentials', () {
    test('geçerli SSID ve parola', () {
      final result = validateWifiCredentials(
        ssid: 'EyeCon-A1B2',
        passphrase: 'gizli-parola',
      );

      expect(result.ssid, isNull);
      expect(result.passphrase, isNull);
    });

    test('boş / çok uzun SSID', () {
      expect(
        validateWifiCredentials(ssid: '  ', passphrase: 'gizli-parola').ssid,
        WifiCredentialError.emptySsid,
      );
      expect(
        validateWifiCredentials(
          ssid: 'a' * 33,
          passphrase: 'gizli-parola',
        ).ssid,
        WifiCredentialError.ssidTooLong,
      );
      // 17 karakter ama 34 bayt.
      expect(
        validateWifiCredentials(
          ssid: 'ç' * 17,
          passphrase: 'gizli-parola',
        ).ssid,
        WifiCredentialError.ssidTooLong,
      );
    });

    test('parola 8-63 karakter olmalı', () {
      expect(
        validateWifiCredentials(ssid: 'x', passphrase: '1234567').passphrase,
        WifiCredentialError.passphraseLength,
      );
      expect(
        validateWifiCredentials(ssid: 'x', passphrase: 'a' * 64).passphrase,
        WifiCredentialError.passphraseLength,
      );
      expect(
        validateWifiCredentials(ssid: 'x', passphrase: 'a' * 63).passphrase,
        isNull,
      );
    });

    test('parola ASCII dışı karakter içeremez', () {
      expect(
        validateWifiCredentials(ssid: 'x', passphrase: 'parolaçğ12').passphrase,
        WifiCredentialError.passphraseCharacters,
      );
    });
  });

  /// SQLite ve bellek içi uygulama aynı sözleşmeyi karşılamalıdır.
  void contract(String name, Future<DeviceRepository> Function() create) {
    group('DeviceRepository ($name)', () {
      late DeviceRepository repository;

      setUp(() async => repository = await create());

      DeviceRecord record(String ssid, DateTime pairedAt) => DeviceRecord(
        hwId: ssid,
        ssid: ssid,
        pskKey: 'device_psk:$ssid',
        pairedAt: pairedAt,
      );

      test('boşken active null', () async {
        expect(await repository.active(), isNull);
      });

      test('kaydeder ve kimliği doldurur', () async {
        final saved = await repository.save(
          record('EyeCon-A1B2', DateTime(2026, 1, 1)),
        );

        expect(saved.id, isNotNull);
        expect(saved.ssid, 'EyeCon-A1B2');
        expect(saved.pskKey, 'device_psk:EyeCon-A1B2');
        expect(saved.pairedAt, DateTime(2026, 1, 1));
      });

      test('aynı hwId yeniden kaydedilince tek satır kalır', () async {
        final first = await repository.save(
          record('EyeCon-A1B2', DateTime(2026, 1, 1)),
        );
        final second = await repository.save(
          record('EyeCon-A1B2', DateTime(2026, 2, 1)),
        );

        expect(second.id, first.id);
        expect(second.pairedAt, DateTime(2026, 2, 1));
      });

      test('active en son eşleştirilen gözlüktür', () async {
        await repository.save(record('EyeCon-AAAA', DateTime(2026, 1, 1)));
        await repository.save(record('EyeCon-BBBB', DateTime(2026, 3, 1)));
        await repository.save(record('EyeCon-CCCC', DateTime(2026, 2, 1)));

        expect((await repository.active())!.ssid, 'EyeCon-BBBB');
      });

      test(
        'markConnected bağlantı bilgilerini yazar; boş değerler eskisini ezmez',
        () async {
          final saved = await repository.save(
            record('EyeCon-A1B2', DateTime(2026, 1, 1)),
          );

          await repository.markConnected(
            id: saved.id!,
            at: DateTime(2026, 4, 1),
            firmware: 'fw-0.2.0',
            protoVersion: 2,
          );
          await repository.markConnected(
            id: saved.id!,
            at: DateTime(2026, 4, 2),
          );

          final device = (await repository.active())!;

          expect(device.lastConnectedAt, DateTime(2026, 4, 2));
          expect(device.firmware, 'fw-0.2.0');
          expect(device.protoVersion, 2);
        },
      );

      test('updateBattery ve remove', () async {
        final saved = await repository.save(
          record('EyeCon-A1B2', DateTime(2026, 1, 1)),
        );

        await repository.updateBattery(saved.id!, 63);
        expect((await repository.active())!.lastBatteryPercent, 63);

        await repository.remove(saved.id!);
        expect(await repository.active(), isNull);
      });
    });
  }

  contract('bellek içi', () async => InMemoryDeviceRepository());

  late Database db;

  setUp(() async {
    db = await AppDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      singleInstance: false,
    );
  });

  tearDown(() => db.close());

  contract('SQLite', () async {
    // contract() setUp'ı, üstteki setUp'tan sonra çalışır.
    return SqliteDeviceRepository(db);
  });

  group('PairedDeviceStore', () {
    late InMemoryDeviceRepository devices;
    late InMemorySecretStore secrets;
    late PairedDeviceStore store;
    var now = DateTime(2026, 5, 1);

    setUp(() {
      devices = InMemoryDeviceRepository();
      secrets = InMemorySecretStore();
      now = DateTime(2026, 5, 1);
      store = PairedDeviceStore(
        devices: devices,
        secrets: secrets,
        clock: () => now,
      );
    });

    test('hiç eşleşme yokken bilgi yok', () async {
      expect(await store.credentials(), isNull);
    });

    test('kaydedilen SSID ve parola geri okunur', () async {
      await store.save(ssid: ' EyeCon-A1B2 ', passphrase: 'gizli-parola');

      final credentials = (await store.credentials())!;

      expect(credentials.ssid, 'EyeCon-A1B2');
      expect(credentials.passphrase, 'gizli-parola');
    });

    test(
      'parola yalnızca güvenli depoya yazılır, Device kaydında yoktur',
      () async {
        await store.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');

        final record = devices.records.single;

        expect(record.pskKey, 'device_psk:EyeCon-A1B2');
        expect(record.toString(), isNot(contains('gizli-parola')));
        expect(secrets.values, {'device_psk:EyeCon-A1B2': 'gizli-parola'});
      },
    );

    test('SQLite satırlarının hiçbir sütunu parolayı içermez', () async {
      final sqliteStore = PairedDeviceStore(
        devices: SqliteDeviceRepository(db),
        secrets: secrets,
        clock: () => now,
      );

      await sqliteStore.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');

      final rows = await db.query('Device');

      expect(rows, hasLength(1));
      expect(
        rows.single.values.map((v) => '$v'),
        everyElement(isNot(contains('gizli-parola'))),
      );
      expect((await sqliteStore.credentials())!.passphrase, 'gizli-parola');
    });

    test(
      'aynı SSID yeniden kaydedilince parola güncellenir, tek kayıt kalır',
      () async {
        await store.save(ssid: 'EyeCon-A1B2', passphrase: 'eski-parola');
        await store.save(ssid: 'EyeCon-A1B2', passphrase: 'yeni-parola');

        expect(devices.records, hasLength(1));
        expect((await store.credentials())!.passphrase, 'yeni-parola');
      },
    );

    test('active en son kaydedilen gözlüktür', () async {
      await store.save(ssid: 'EyeCon-AAAA', passphrase: 'parola-aaaa');
      now = now.add(const Duration(days: 1));
      await store.save(ssid: 'EyeCon-BBBB', passphrase: 'parola-bbbb');

      expect((await store.credentials())!.ssid, 'EyeCon-BBBB');
    });

    test('forget: parola ve kayıt silinir, önceki gözlük etkin olur', () async {
      await store.save(ssid: 'EyeCon-AAAA', passphrase: 'parola-aaaa');
      now = now.add(const Duration(days: 1));
      await store.save(ssid: 'EyeCon-BBBB', passphrase: 'parola-bbbb');

      await store.forget();

      expect(secrets.values.containsKey('device_psk:EyeCon-BBBB'), isFalse);
      expect((await store.credentials())!.ssid, 'EyeCon-AAAA');
    });

    test('parola güvenli depoda yoksa bilgi yok sayılır', () async {
      await store.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');
      secrets.values.clear();

      expect(await store.credentials(), isNull);
    });

    test('markConnected ve recordBattery etkin gözlüğü günceller', () async {
      await store.save(ssid: 'EyeCon-A1B2', passphrase: 'gizli-parola');

      await store.markConnected(firmware: 'fw-0.2.0', protoVersion: 2);
      await store.recordBattery(55);

      final device = (await store.active())!;

      expect(device.firmware, 'fw-0.2.0');
      expect(device.protoVersion, 2);
      expect(device.lastConnectedAt, now);
      expect(device.lastBatteryPercent, 55);
    });

    test(
      'gözlük yokken markConnected / recordBattery sessizce geçer',
      () async {
        await store.markConnected(firmware: 'x', protoVersion: 2);
        await store.recordBattery(10);
      },
    );
  });
}
