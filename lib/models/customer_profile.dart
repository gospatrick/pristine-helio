/// CustomerProfile — account and installation details for the customer.
/// Kept separate from sensor/monitoring data.
class CustomerProfile {
  final String name;
  final String phone;
  final String email;
  final String location;
  final double capacityKwp;
  final int panelCount;
  final String installDate;

  const CustomerProfile({
    required this.name,
    required this.phone,
    required this.email,
    required this.location,
    required this.capacityKwp,
    required this.panelCount,
    required this.installDate,
  });

  /// Up to two initials derived from [name], e.g. "Arjun Mehta" → "AM".
  String get initials {
    final letters = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    return letters.isEmpty ? '?' : letters;
  }

  CustomerProfile copyWith({
    String? name,
    String? phone,
    String? email,
    String? location,
    double? capacityKwp,
    int? panelCount,
    String? installDate,
  }) {
    return CustomerProfile(
      name: name ?? this.name,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      location: location ?? this.location,
      capacityKwp: capacityKwp ?? this.capacityKwp,
      panelCount: panelCount ?? this.panelCount,
      installDate: installDate ?? this.installDate,
    );
  }
}
