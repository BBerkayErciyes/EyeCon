/// Boşluk, parantez, tire ve nokta temizlenir. 7-15 haneli, isteğe bağlı baştaki
/// `+` ile geçerli sayılır; aksi halde null.
String? normalizePhoneNumber(String input) {
  final cleaned = input.replaceAll(RegExp(r'[\s()\-.]'), '');

  return RegExp(r'^\+?\d{7,15}$').hasMatch(cleaned) ? cleaned : null;
}
