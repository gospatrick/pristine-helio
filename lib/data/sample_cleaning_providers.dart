import '../models/cleaning_service_provider.dart';

/// Clearly labelled development/demo sample providers kept strictly separate
/// from UI widgets and NEVER mixed into verified production backend results.
///
/// Contains zero fabricated real company names, phone numbers, street
/// addresses, customer reviews, or ratings.
const List<CleaningServiceProvider> kSampleCleaningProviders = [
  CleaningServiceProvider(
    id: 'sample_dev_01',
    companyName: 'Sample Provider 01 (Dev Listing)',
    shortDescription:
        'Development sample entry demonstrating deionized water brushing and dust removal workflows.',
    serviceLocation: 'Sample Service Region A (Dev)',
    offeredServices: [
      CleaningServiceCategory.solarPanelCleaning,
      CleaningServiceCategory.professionalPanelWashing,
      CleaningServiceCategory.dustAndSoilingRemoval,
    ],
    availabilityInfo: 'Sample listing — live schedule enabled upon backend verification',
    isVerified: false,
    isSampleData: true,
    active: true,
  ),
  CleaningServiceProvider(
    id: 'sample_dev_02',
    companyName: 'Sample Provider 02 (Dev Listing)',
    shortDescription:
        'Development sample entry for residential rooftop washing and post-wash glass inspection.',
    serviceLocation: 'Sample Service Region B (Dev)',
    offeredServices: [
      CleaningServiceCategory.solarPanelCleaning,
      CleaningServiceCategory.solarPanelInspection,
      CleaningServiceCategory.preventiveMaintenance,
    ],
    availabilityInfo: 'Sample listing — awaiting verified company onboarding',
    isVerified: false,
    isSampleData: true,
    active: true,
  ),
  CleaningServiceProvider(
    id: 'sample_dev_03',
    companyName: 'Sample Provider 03 (Dev Listing)',
    shortDescription:
        'Development sample entry focused on seasonal pollen, bird-dropping, and heavy dust soiling removal.',
    serviceLocation: 'Sample Service Region C (Dev)',
    offeredServices: [
      CleaningServiceCategory.dustAndSoilingRemoval,
      CleaningServiceCategory.professionalPanelWashing,
      CleaningServiceCategory.preventiveMaintenance,
    ],
    isVerified: false,
    isSampleData: true,
    active: true,
  ),
  CleaningServiceProvider(
    id: 'sample_dev_04',
    companyName: 'Sample Provider 04 (Dev Listing)',
    shortDescription:
        'Development sample entry for routine array inspection and scheduled surface maintenance.',
    serviceLocation: 'Sample Service Region D (Dev)',
    offeredServices: [
      CleaningServiceCategory.solarPanelCleaning,
      CleaningServiceCategory.solarPanelInspection,
    ],
    isVerified: false,
    isSampleData: true,
    active: true,
  ),
];
