import 'package:flutter/material.dart';

/// Confirmed cleaning & maintenance service categories offered by providers.
enum CleaningServiceCategory {
  solarPanelCleaning,
  professionalPanelWashing,
  dustAndSoilingRemoval,
  solarPanelInspection,
  preventiveMaintenance;

  String get label {
    switch (this) {
      case CleaningServiceCategory.solarPanelCleaning:
        return 'Solar Panel Cleaning';
      case CleaningServiceCategory.professionalPanelWashing:
        return 'Professional Panel Washing';
      case CleaningServiceCategory.dustAndSoilingRemoval:
        return 'Dust & Soiling Removal';
      case CleaningServiceCategory.solarPanelInspection:
        return 'Solar Panel Inspection';
      case CleaningServiceCategory.preventiveMaintenance:
        return 'Preventive Maintenance';
    }
  }

  String get keyName => name;

  IconData get icon {
    switch (this) {
      case CleaningServiceCategory.solarPanelCleaning:
        return Icons.solar_power_rounded;
      case CleaningServiceCategory.professionalPanelWashing:
        return Icons.water_drop_rounded;
      case CleaningServiceCategory.dustAndSoilingRemoval:
        return Icons.cleaning_services_rounded;
      case CleaningServiceCategory.solarPanelInspection:
        return Icons.search_rounded;
      case CleaningServiceCategory.preventiveMaintenance:
        return Icons.build_circle_outlined;
    }
  }

  /// Parses confirmed backend service identifiers without assuming unconfirmed ones.
  static CleaningServiceCategory? fromString(String? raw) {
    if (raw == null) return null;
    final norm = raw.trim().toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    for (final value in CleaningServiceCategory.values) {
      if (value.name.toLowerCase() == norm ||
          value.label.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '') == norm) {
        return value;
      }
    }
    switch (norm) {
      case 'solarpanelcleaning':
      case 'panelcleaning':
      case 'cleaning':
        return CleaningServiceCategory.solarPanelCleaning;
      case 'professionalpanelwashing':
      case 'panelwashing':
      case 'washing':
        return CleaningServiceCategory.professionalPanelWashing;
      case 'dustandsoilingremoval':
      case 'dustremoval':
      case 'soilingremoval':
        return CleaningServiceCategory.dustAndSoilingRemoval;
      case 'solarpanelinspection':
      case 'panelinspection':
      case 'inspection':
        return CleaningServiceCategory.solarPanelInspection;
      case 'preventivemaintenance':
      case 'maintenance':
        return CleaningServiceCategory.preventiveMaintenance;
      default:
        return null;
    }
  }
}

/// Data model representing a solar panel cleaning service provider.
///
/// Only verified backend records should expose real company ratings and contact
/// numbers. Development sample records are explicitly marked with
/// [isSampleData] = true and [isVerified] = false.
class CleaningServiceProvider {
  final String id;
  final String companyName;
  final String shortDescription;
  final String serviceLocation;
  final List<CleaningServiceCategory> offeredServices;
  final double? verifiedRating;
  final int? verifiedReviewCount;
  final String? verifiedContactNumber;
  final String? verifiedContactEmail;
  final String? availabilityInfo;
  final String? logoUrl;
  final bool isVerified;
  final bool isSampleData;
  final bool active;

  const CleaningServiceProvider({
    required this.id,
    required this.companyName,
    required this.shortDescription,
    required this.serviceLocation,
    required this.offeredServices,
    this.verifiedRating,
    this.verifiedReviewCount,
    this.verifiedContactNumber,
    this.verifiedContactEmail,
    this.availabilityInfo,
    this.logoUrl,
    this.isVerified = false,
    this.isSampleData = false,
    this.active = true,
  });

  bool get showVerifiedRating =>
      isVerified && !isSampleData && verifiedRating != null;

  bool get showVerifiedContactNumber =>
      isVerified &&
      !isSampleData &&
      verifiedContactNumber != null &&
      verifiedContactNumber!.trim().isNotEmpty;

  bool get showVerifiedContactEmail =>
      isVerified &&
      !isSampleData &&
      verifiedContactEmail != null &&
      verifiedContactEmail!.trim().isNotEmpty;

  static CleaningServiceProvider? fromJson(
    String id,
    Map<String, dynamic> json,
  ) {
    final name = (json['companyName'] ?? json['company_name'] ?? '').toString().trim();
    final desc =
        (json['shortDescription'] ?? json['short_description'] ?? '').toString().trim();
    final loc =
        (json['serviceLocation'] ?? json['service_location'] ?? '').toString().trim();
    if (name.isEmpty || loc.isEmpty) return null;

    final rawServices = json['offeredServices'] ?? json['offered_services'];
    final services = <CleaningServiceCategory>[];
    if (rawServices is List) {
      for (final item in rawServices) {
        final parsed = CleaningServiceCategory.fromString(item?.toString());
        if (parsed != null && !services.contains(parsed)) {
          services.add(parsed);
        }
      }
    }
    if (services.isEmpty) return null;

    final verified =
        json['isVerified'] == true || json['is_verified'] == true;
    final sample =
        json['isSampleData'] == true || json['is_sample_data'] == true;
    final active = json['active'] != false;

    final rawRating = json['verifiedRating'] ?? json['verified_rating'];
    final parsedRating =
        rawRating is num ? rawRating.toDouble() : double.tryParse('$rawRating');

    final rawReviews =
        json['verifiedReviewCount'] ?? json['verified_review_count'];
    final parsedReviews =
        rawReviews is num ? rawReviews.toInt() : int.tryParse('$rawReviews');

    String? cleanOpt(dynamic value) {
      final s = value?.toString().trim();
      return (s == null || s.isEmpty) ? null : s;
    }

    return CleaningServiceProvider(
      id: id,
      companyName: name,
      shortDescription: desc,
      serviceLocation: loc,
      offeredServices: List.unmodifiable(services),
      verifiedRating:
          verified && !sample && parsedRating != null && parsedRating > 0 && parsedRating <= 5
              ? parsedRating
              : null,
      verifiedReviewCount: verified && !sample ? parsedReviews : null,
      verifiedContactNumber: verified && !sample
          ? cleanOpt(json['verifiedContactNumber'] ?? json['verified_contact_number'])
          : null,
      verifiedContactEmail: verified && !sample
          ? cleanOpt(json['verifiedContactEmail'] ?? json['verified_contact_email'])
          : null,
      availabilityInfo:
          cleanOpt(json['availabilityInfo'] ?? json['availability_info']),
      logoUrl: cleanOpt(json['logoUrl'] ?? json['logo_url']),
      isVerified: verified && !sample,
      isSampleData: sample,
      active: active,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'company_name': companyName,
        'short_description': shortDescription,
        'service_location': serviceLocation,
        'offered_services': offeredServices.map((s) => s.keyName).toList(),
        if (verifiedRating != null) 'verified_rating': verifiedRating,
        if (verifiedReviewCount != null)
          'verified_review_count': verifiedReviewCount,
        if (verifiedContactNumber != null)
          'verified_contact_number': verifiedContactNumber,
        if (verifiedContactEmail != null)
          'verified_contact_email': verifiedContactEmail,
        if (availabilityInfo != null) 'availability_info': availabilityInfo,
        if (logoUrl != null) 'logo_url': logoUrl,
        'is_verified': isVerified,
        'is_sample_data': isSampleData,
        'active': active,
      };
}

/// Honest workflow status for customer quotes and external contact actions.
/// Opening an external contact link never marks a booking as confirmed.
enum ServiceQuoteStatus {
  draftPendingBackend,
  submittedToBackend,
  contactOpenedNotBooked;

  String get label {
    switch (this) {
      case ServiceQuoteStatus.draftPendingBackend:
        return 'Quote Saved Locally (Awaiting Backend Dispatch)';
      case ServiceQuoteStatus.submittedToBackend:
        return 'Quote Request Sent';
      case ServiceQuoteStatus.contactOpenedNotBooked:
        return 'Contact Opened — Booking Not Confirmed';
    }
  }
}

/// Customer-initiated quote or contact log entry.
class ServiceQuoteRequest {
  final String id;
  final String providerId;
  final String providerName;
  final String? customerUid;
  final String customerName;
  final String customerEmail;
  final String siteLabel;
  final List<CleaningServiceCategory> requestedServices;
  final String notes;
  final DateTime createdAt;
  final ServiceQuoteStatus status;

  const ServiceQuoteRequest({
    required this.id,
    required this.providerId,
    required this.providerName,
    this.customerUid,
    required this.customerName,
    required this.customerEmail,
    required this.siteLabel,
    required this.requestedServices,
    required this.notes,
    required this.createdAt,
    required this.status,
  });

  ServiceQuoteRequest copyWith({ServiceQuoteStatus? status}) {
    return ServiceQuoteRequest(
      id: id,
      providerId: providerId,
      providerName: providerName,
      customerUid: customerUid,
      customerName: customerName,
      customerEmail: customerEmail,
      siteLabel: siteLabel,
      requestedServices: requestedServices,
      notes: notes,
      createdAt: createdAt,
      status: status ?? this.status,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'provider_id': providerId,
        'provider_name': providerName,
        if (customerUid != null) 'customer_uid': customerUid,
        'customer_name': customerName,
        'customer_email': customerEmail,
        'site_label': siteLabel,
        'requested_services':
            requestedServices.map((s) => s.keyName).toList(),
        'notes': notes,
        'created_at': createdAt.toUtc().toIso8601String(),
        'status': status.name,
      };

  static ServiceQuoteRequest? fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    final providerId = (json['provider_id'] ?? '').toString().trim();
    final providerName = (json['provider_name'] ?? '').toString().trim();
    if (id.isEmpty || providerId.isEmpty || providerName.isEmpty) return null;

    final rawServices = json['requested_services'];
    final services = <CleaningServiceCategory>[];
    if (rawServices is List) {
      for (final item in rawServices) {
        final parsed = CleaningServiceCategory.fromString(item?.toString());
        if (parsed != null) services.add(parsed);
      }
    }

    final statusName = (json['status'] ?? '').toString();
    final status = ServiceQuoteStatus.values.firstWhere(
      (s) => s.name == statusName,
      orElse: () => ServiceQuoteStatus.draftPendingBackend,
    );

    final createdAt = DateTime.tryParse(
          (json['created_at'] ?? '').toString(),
        )?.toLocal() ??
        DateTime.now();

    return ServiceQuoteRequest(
      id: id,
      providerId: providerId,
      providerName: providerName,
      customerUid: (json['customer_uid'] as String?)?.trim(),
      customerName: (json['customer_name'] ?? '').toString(),
      customerEmail: (json['customer_email'] ?? '').toString(),
      siteLabel: (json['site_label'] ?? '').toString(),
      requestedServices: List.unmodifiable(services),
      notes: (json['notes'] ?? '').toString(),
      createdAt: createdAt,
      status: status,
    );
  }
}
