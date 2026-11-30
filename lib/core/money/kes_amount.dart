/// Parses and canonicalizes a KES amount without floating-point arithmetic.
///
/// KES is represented in minor units (cents) and capped at KES 10,000.00
/// for the native wallet transfer/tip capabilities.
String? normalizeKesAmount(String input) {
  final value = input.trim();
  if (!RegExp(r'^[0-9]+(?:\.[0-9]{1,2})?$').hasMatch(value)) {
    return null;
  }
  final parts = value.split('.');
  final whole = BigInt.tryParse(parts.first);
  if (whole == null) return null;
  final fraction = parts.length == 1
      ? '00'
      : parts[1].padRight(2, '0');
  final cents = BigInt.tryParse(fraction);
  if (cents == null) return null;
  final minorUnits = whole * BigInt.from(100) + cents;
  if (minorUnits <= BigInt.zero || minorUnits > BigInt.from(1000000)) {
    return null;
  }
  final canonicalWhole = (minorUnits ~/ BigInt.from(100)).toString();
  final canonicalCents = (minorUnits % BigInt.from(100)).toString().padLeft(2, '0');
  return '$canonicalWhole.$canonicalCents';
}
