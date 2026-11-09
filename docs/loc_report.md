# Gerçek kod satırı ölçümü

Bu dosya `scripts/count_loc.py` ile üretilir (`python scripts/count_loc.py --report docs/loc_report.md`).

## Sonuç

| Kategori | Dosya | Toplam satır | Boş olmayan | SLOC | KDSI |
|---|---:|---:|---:|---:|---:|
| Dart lib (mobile_app/lib) | 177 | 21264 | 17850 | 16049 | 16.05 |
| Dart test (mobile_app/test) | 111 | 26775 | 21996 | 21734 | 21.73 |
| Kotlin (mobile_app/android) | 4 | 580 | 494 | 414 | 0.41 |
| Dart mock_esp32 (tools/mock_esp32) | 12 | 5992 | 5235 | 5018 | 5.02 |
| Python (tools/model_eval, scripts, ai_vision_models) | 13 | 3342 | 2682 | 2425 | 2.42 |
| **Toplam** | 317 | 57953 | 48257 | 45640 | 45.64 |

## SRS tahmini ile karşılaştırma

SRS'teki en olası tahmin: 10.63 KDSI.

| Ölçüm | KDSI |
|---|---:|
| Test dahil toplam SLOC | 45.64 |
| Test hariç (üretim ve araç kodu) SLOC | 23.91 |
| Yalnız Dart lib + Kotlin (uygulama) | 16.46 |
| SRS en olası | 10.63 |

## Yöntem

- Toplam satır: dosyadaki tüm satırlar. Boş olmayan: yalnız boşluk olmayanlar.
- SLOC: boş olmayan satırlardan yorum-yalnız satırlar çıkarılır. Dart/Kotlin'de `//`, `///` ve `/* */`;
  Python'da `#` ve satır başındaki üç tırnaklı (docstring) bloklar yorum sayılır.
  Kod ile aynı satırdaki sonek yorum kod satırı sayılır. Dize içeriği ayrıştırılmaz; kaba tahmindir.
- Hariç: `*.g.dart`, `*.freezed.dart`, `app_localizations*.dart`; `build/`, `.dart_tool/`, `.venv/`,
  `__pycache__/`, `.gradle/` dizinleri; docs. Gömülü yazılım (`embedded_esp32`) ve `tools/device_test` ölçülmedi.
- Python kategorisi: `tools/model_eval`, `scripts`, `ai_vision_models`.


## Test sayısı

`flutter test`: 1200 test (değer komut satırından verildi; script test saymaz).