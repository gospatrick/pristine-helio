/// CustomerAccount — verified customer profile stored separately from
/// authentication credentials in Firebase Realtime Database (`/users/{uid}`).
class CustomerAccount {
  final String uid;
  final String fullName;
  final String username;
  final String email;
  final bool emailVerified;
  final String role;
  final DateTime? createdAt;

  const CustomerAccount({
    required this.uid,
    required this.fullName,
    required this.username,
    required this.email,
    this.emailVerified = false,
    this.role = 'customer',
    this.createdAt,
  });

  bool get isAdmin => role.trim().toLowerCase() == 'admin';

  CustomerAccount copyWith({
    String? fullName,
    String? username,
    String? email,
    bool? emailVerified,
    String? role,
    DateTime? createdAt,
  }) {
    return CustomerAccount(
      uid: uid,
      fullName: fullName ?? this.fullName,
      username: username ?? this.username,
      email: email ?? this.email,
      emailVerified: emailVerified ?? this.emailVerified,
      role: role ?? this.role,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'fullName': fullName,
        'username': username,
        'email': email,
        'emailVerified': emailVerified,
        'role': role,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };

  factory CustomerAccount.fromJson(Map<String, dynamic> json) {
    final uid = (json['uid'] as String?)?.trim();
    if (uid == null || uid.isEmpty) {
      throw const FormatException('CustomerAccount requires a non-empty uid.');
    }
    final rawCreated = json['createdAt'] as String?;
    return CustomerAccount(
      uid: uid,
      fullName: (json['fullName'] as String?)?.trim() ?? '',
      username: (json['username'] as String?)?.trim().toLowerCase() ?? '',
      email: (json['email'] as String?)?.trim() ?? '',
      emailVerified: json['emailVerified'] == true,
      role: (json['role'] as String?)?.trim() ?? 'customer',
      createdAt: rawCreated != null ? DateTime.tryParse(rawCreated) : null,
    );
  }
}

/// Validation helpers for registration, login, and pairing forms.
class AuthValidation {
  static final RegExp _usernameRe = RegExp(r'^[a-zA-Z0-9_]{3,24}$');
  static final RegExp _emailRe = RegExp(
    r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$',
  );
  static final RegExp _upperRe = RegExp(r'[A-Z]');
  static final RegExp _lowerRe = RegExp(r'[a-z]');
  static final RegExp _digitRe = RegExp(r'[0-9]');

  static String? validateFullName(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'Enter your full name.';
    if (trimmed.length < 2) return 'Full name must be at least 2 characters.';
    if (trimmed.length > 80) return 'Full name cannot exceed 80 characters.';
    return null;
  }

  static String? validateUsername(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'Choose a unique username.';
    if (!_usernameRe.hasMatch(trimmed)) {
      return 'Username must be 3–24 letters, digits, or underscores.';
    }
    return null;
  }

  static String? validateEmail(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return 'Enter an email address.';
    if (!_emailRe.hasMatch(trimmed)) return 'Enter a valid email address.';
    return null;
  }

  static String? validatePassword(String value) {
    if (value.isEmpty) return 'Enter a password.';
    if (value.length < 8) return 'Password must be at least 8 characters.';
    if (!_upperRe.hasMatch(value)) {
      return 'Password must include at least 1 uppercase letter.';
    }
    if (!_lowerRe.hasMatch(value)) {
      return 'Password must include at least 1 lowercase letter.';
    }
    if (!_digitRe.hasMatch(value)) {
      return 'Password must include at least 1 number.';
    }
    return null;
  }

  static String? validateConfirmPassword(String password, String confirm) {
    if (confirm.isEmpty) return 'Confirm your password.';
    if (password != confirm) return 'Passwords do not match.';
    return null;
  }
}
