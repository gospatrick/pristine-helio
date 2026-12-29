import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../models/customer_profile.dart';
import 'label_value_row.dart';

/// ProfileCard — customer account and installation details.
class ProfileCard extends StatelessWidget {
  final CustomerProfile profile;

  const ProfileCard({super.key, required this.profile});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  gradient: AppTheme.solarGradient,
                  shape: BoxShape.circle,
                ),
                child: Text(
                  profile.initials,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    const Text(
                      'Customer',
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecond),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: AppTheme.divider),
          const SizedBox(height: 8),
          LabelValueRow(
            icon: Icons.phone_rounded,
            iconColor: AppTheme.accentGreen,
            label: 'Phone',
            value: profile.phone,
          ),
          LabelValueRow(
            icon: Icons.email_rounded,
            iconColor: AppTheme.accentBlue,
            label: 'Email',
            value: profile.email,
          ),
          LabelValueRow(
            icon: Icons.location_on_rounded,
            iconColor: AppTheme.accentRed,
            label: 'Installation Address',
            value: profile.location,
          ),
          LabelValueRow(
            icon: Icons.solar_power_rounded,
            iconColor: AppTheme.accentSolar,
            label: 'Panel Capacity',
            value: '${profile.capacityKwp.toStringAsFixed(1)} kWp · ${profile.panelCount} panels',
          ),
          LabelValueRow(
            icon: Icons.today_rounded,
            iconColor: AppTheme.accentPurple,
            label: 'Installation Date',
            value: profile.installDate,
          ),
        ],
      ),
    );
  }
}
