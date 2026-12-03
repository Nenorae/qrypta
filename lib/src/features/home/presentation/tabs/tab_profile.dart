// lib/src/features/home/presentation/tabs/tab_profile.dart

import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qrypta/src/core/config/blockchain_config.dart';
import 'package:qrypta/src/core/data/models/btid_credential_model.dart';
import 'package:qrypta/src/features/authentication/presentation/providers/btid_provider.dart';
import 'package:qrypta/src/features/profile/presentation/widgets/security_group.dart';
import 'package:qrypta/src/features/transaction/logic/payment_controller.dart';
import 'package:qrypta/src/features/transaction/presentation/screens/levy_payment_screen.dart';
import 'package:qrypta/src/features/transaction/presentation/screens/levy_receipt_screen.dart';
import 'package:qrypta/src/features/verification/presentation/screens/privacy_audit_screen.dart';

class TabProfile extends ConsumerStatefulWidget {
  const TabProfile({super.key});

  @override
  ConsumerState<TabProfile> createState() => _TabProfileState();
}

class _TabProfileState extends ConsumerState<TabProfile> {
  bool _hotelAuto = true;
  bool _levyShare = true;
  bool _marketing = false;

  @override
  Widget build(BuildContext context) {
    final btidCred = ref.watch(btidCredentialProvider);
    final profilePhotoBytes = ref.watch(localPassportPhotoProvider).valueOrNull;
    final fullName = (btidCred?.fullName.isNotEmpty == true) ? btidCred!.fullName : 'Guest Traveler';
    final btidNumber = (btidCred?.btidNumber.isNotEmpty == true) ? btidCred!.btidNumber : 'Belum terdaftar';
    final nationality = btidCred?.nationality ?? '-';
    final isPaid = btidCred?.isLevyPaid ?? false;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0F1D),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Profile & Privacy Controls',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          children: [
            // 1. Traveler Identity Header
            _buildProfileHeader(
              context,
              fullName,
              btidNumber,
              nationality,
              profilePhotoBytes,
              btidCred,
            ),
            const SizedBox(height: 18),

            // 2. Trust & Privacy Hub
            _buildSectionHeader('Trust & Identity Hub'),
            const SizedBox(height: 8),
            _buildTile(
              icon: Icons.security_rounded,
              title: 'Privacy & Activity Centre',
              subtitle: 'Audit logs, shared attributes, and revoke access',
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const PrivacyAuditScreen()),
                );
              },
            ),
            const SizedBox(height: 8),
            _buildTile(
              icon: Icons.receipt_long_rounded,
              title: 'Official Tourist Levy Receipt',
              subtitle: isPaid ? 'View on-chain Bapenda receipt' : 'Status: Unpaid (IDR 150,000)',
              badge: isPaid ? 'Paid' : 'Due',
              badgeColor: isPaid ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
              onTap: () {
                if (isPaid) {
                  final txHash = btidCred?.levyTxHash ??
                      (ref.read(paymentControllerProvider).lastLevyReceipt?.txHash ?? '');

                  if (txHash.isEmpty) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Kuitansi transaksi belum terbit di blockchain.'),
                        backgroundColor: Colors.orangeAccent,
                      ),
                    );
                    return;
                  }

                  final receiptRef = btidCred?.levyReceiptRef ?? 'LVY-PENDING';
                  final receipt = LevyReceiptData(
                    receiptRef: receiptRef,
                    touristName: fullName,
                    btidNumber: btidNumber,
                    passportMasked: btidCred?.passportMasked ?? '••••••',
                    amount: 'IDR 150,000',
                    amountRaw: 150000,
                    paymentMethod: 'Qrypta IDRT Wallet Balance',
                    txHash: txHash,
                    timestamp: DateTime.now(),
                    bapendaAddress: BlockchainConfig.bapendaTreasuryAddress,
                    mrzLine1: LevyReceiptData.generateMrzLine1(receiptRef, 150000),
                    mrzLine2: LevyReceiptData.generateMrzLine2(btidNumber),
                  );
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => LevyReceiptScreen(receipt: receipt)),
                  );
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const LevyPaymentScreen()),
                  );
                }
              },
            ),
            const SizedBox(height: 8),
            _buildTile(
              icon: Icons.directions_car_rounded,
              title: 'Driving Credential Status',
              subtitle: btidCred != null
                  ? 'International Driving Permit required (${btidCred.nationality})'
                  : 'International Driving Permit required for vehicle rental',
              badge: 'IDP Info',
              badgeColor: const Color(0xFF94A3B8),
              onTap: () => _showDrivingDetails(context, nationality),
            ),
            const SizedBox(height: 20),

            // 3. Global Privacy Permissions (Toggles)
            _buildSectionHeader('Global Privacy Permissions'),
            const SizedBox(height: 8),
            _buildSwitchTile(
              title: 'Hotel Fast-Track Auto Check-in',
              subtitle: 'Auto-share check-in attributes with properties visited within 30 days',
              value: _hotelAuto,
              onChanged: (val) => setState(() => _hotelAuto = val),
            ),
            const SizedBox(height: 8),
            _buildSwitchTile(
              title: 'Merchant Levy Verification',
              subtitle: 'Allow accredited merchants to verify Levy status (returns boolean only)',
              value: _levyShare,
              onChanged: (val) => setState(() => _levyShare = val),
            ),
            const SizedBox(height: 8),
            _buildSwitchTile(
              title: 'Anonymous Local Offers',
              subtitle: 'Share nationality for regional cultural discounts (Zero name or PII)',
              value: _marketing,
              onChanged: (val) => setState(() => _marketing = val),
            ),
            const SizedBox(height: 20),

            // 4. Web3 Wallet & Key Security (Qrypta SecurityGroup)
            _buildSectionHeader('Web3 Security & Cryptographic Vault'),
            const SizedBox(height: 8),
            const SecurityGroup(),
            const SizedBox(height: 20),

            // 5. System Philosophy & Principles
            _buildPrinciplesCard(),
            const SizedBox(height: 120),
          ],
        ),
      ),
    );
  }

  Widget _buildProfileHeader(
    BuildContext context,
    String fullName,
    String btidNumber,
    String nationality,
    Uint8List? profilePhotoBytes,
    BtidCredentialModel? btidCred,
  ) {
    final flag = _countryFlagEmoji(nationality);
    final summary = btidCred?.passportAuthSummary;
    final String statusBadgeText;
    final Color statusBadgeColor;
    final Color statusBgColor;

    if (btidCred == null) {
      statusBadgeText = 'GUEST · NO ACTIVE CREDENTIAL';
      statusBadgeColor = const Color(0xFF94A3B8);
      statusBgColor = const Color(0xFF1E293B);
    } else if (summary?.isGenuine == true) {
      statusBadgeText = 'PASSPORT AUTHENTICATED · CSCA VERIFIED';
      statusBadgeColor = const Color(0xFF34D399);
      statusBgColor = const Color(0xFF065F46).withValues(alpha: 0.4);
    } else if (summary?.isUnverifiedNoTrustAnchor == true) {
      statusBadgeText = 'CHIP AUTHENTICATED · UNVERIFIED TRUST ANCHOR';
      statusBadgeColor = const Color(0xFFF59E0B);
      statusBgColor = const Color(0xFF78350F).withValues(alpha: 0.35);
    } else {
      statusBadgeText = 'BTID ACTIVE · ${btidCred.nationality}';
      statusBadgeColor = const Color(0xFF2DD4BF);
      statusBgColor = const Color(0xFF0F766E).withValues(alpha: 0.35);
    }

    final bool hasPhoto =
        profilePhotoBytes != null && profilePhotoBytes.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF1F2937)),
      ),
      child: Row(
        children: [
          Tooltip(
            message: hasPhoto
                ? 'Foto Chip Paspor (Terenkripsi Lokal)'
                : 'Belum ada foto chip paspor lokal',
            child: InkWell(
              onTap: hasPhoto
                  ? () => _showPhotoPreviewDialog(context, profilePhotoBytes)
                  : null,
              borderRadius: BorderRadius.circular(16),
              child: Stack(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF0F766E), Color(0xFF2DD4BF)],
                      ),
                      borderRadius: BorderRadius.circular(16),
                      border: hasPhoto
                          ? Border.all(
                              color: const Color(0xFF2DD4BF).withValues(alpha: 0.7),
                              width: 1.5,
                            )
                          : null,
                    ),
                    child: hasPhoto
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(14.5),
                            child: Image.memory(
                              profilePhotoBytes,
                              width: 56,
                              height: 56,
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) =>
                                  const Icon(
                                Icons.person_rounded,
                                color: Colors.white,
                                size: 30,
                              ),
                            ),
                          )
                        : const Icon(
                            Icons.person_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                  ),
                  if (hasPhoto)
                    Positioned(
                      right: -1,
                      bottom: -1,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0A0F1D),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0xFF2DD4BF)),
                        ),
                        child: const Icon(
                          Icons.lock_rounded,
                          color: Color(0xFF2DD4BF),
                          size: 10,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        fullName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(flag, style: const TextStyle(fontSize: 16)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  btidNumber,
                  style: const TextStyle(
                    color: Color(0xFF2DD4BF),
                    fontFamily: 'monospace',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: statusBgColor,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    statusBadgeText,
                    style: TextStyle(
                      color: statusBadgeColor,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                if (hasPhoto) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Foto Chip Paspor (Terenkripsi Lokal)',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showPhotoPreviewDialog(BuildContext context, Uint8List photoBytes) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF111827),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Foto Chip Paspor (Terenkripsi Lokal)',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.memory(
                  photoBytes,
                  width: 220,
                  height: 280,
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Disimpan lokal dengan AES-256-GCM · Tidak pernah dikirim ke server (R9)',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'Close',
                  style: TextStyle(color: Color(0xFF2DD4BF)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const Map<String, String> _alpha3ToAlpha2 = {
    'IDN': 'ID',
    'GBR': 'GB',
    'AUS': 'AU',
    'SGP': 'SG',
    'USA': 'US',
    'MYS': 'MY',
    'JPN': 'JP',
    'KOR': 'KR',
    'CHN': 'CN',
    'IND': 'IN',
    'DEU': 'DE',
    'FRA': 'FR',
    'NLD': 'NL',
    'NZL': 'NZ',
    'CAN': 'CA',
    'THA': 'TH',
    'PHL': 'PH',
    'VNM': 'VN',
    'ESP': 'ES',
    'ITA': 'IT',
    'CHE': 'CH',
    'ARE': 'AE',
    'SAU': 'SA',
    'BRA': 'BR',
    'ZAF': 'ZA',
    'TWN': 'TW',
    'HKG': 'HK',
    'TUR': 'TR',
    'RUS': 'RU',
    'SWE': 'SE',
    'NOR': 'NO',
    'DNK': 'DK',
    'FIN': 'FI',
    'IRL': 'IE',
    'PRT': 'PT',
    'POL': 'PL',
    'AUT': 'AT',
    'BEL': 'BE',
  };

  static String _countryFlagEmoji(String code) {
    final normalized = code.trim().toUpperCase();
    if (normalized == 'UTO') return '🏳️';
    final alpha2 = normalized.length == 2
        ? normalized
        : _alpha3ToAlpha2[normalized];
    if (alpha2 == null || alpha2.length != 2) return '🌍';
    final int first = alpha2.codeUnitAt(0);
    final int second = alpha2.codeUnitAt(1);
    if (first < 0x41 || first > 0x5A || second < 0x41 || second > 0x5A) {
      return '🌍';
    }
    return String.fromCharCodes([
      0x1F1E6 + (first - 0x41),
      0x1F1E6 + (second - 0x41),
    ]);
  }

  Widget _buildSectionHeader(String title) {
    return Text(
      title,
      style: const TextStyle(
        color: Color(0xFF94A3B8),
        fontSize: 12,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _buildTile({
    required IconData icon,
    required String title,
    required String subtitle,
    String? badge,
    Color? badgeColor,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF111827),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF1F2937)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF2DD4BF).withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: const Color(0xFF2DD4BF), size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                  ),
                ],
              ),
            ),
            if (badge != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: (badgeColor ?? const Color(0xFF2DD4BF)).withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    color: badgeColor ?? const Color(0xFF2DD4BF),
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            const Icon(Icons.chevron_right_rounded, color: Color(0xFF64748B), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    required String title,
    required String subtitle,
    required bool value,
    required Function(bool) onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF111827),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF1F2937)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            activeColor: const Color(0xFF2DD4BF),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _buildPrinciplesCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: const [
          Row(
            children: [
              Icon(Icons.policy_rounded, size: 16, color: Color(0xFF2DD4BF)),
              SizedBox(width: 8),
              Text(
                'Bali Tourist ID Privacy Covenant',
                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          SizedBox(height: 6),
          Text(
            '• Verify Once: No paper passport photocopying at hotels or merchants.\n• Share Selectively: Only government-regulated minimum attributes.\n• Zero Biometrics: Face vectors never leave device enclave.\n• Immutable Audit: All consents anchored to Hyperledger Besu.',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11, height: 1.5),
          ),
        ],
      ),
    );
  }

  void _showDrivingDetails(BuildContext context, String nationality) {
    final countryDisplay = nationality.trim().isNotEmpty && nationality != '-'
        ? nationality.trim().toUpperCase()
        : 'Passport Issuing Country';

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF111827),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: const [
            Icon(Icons.directions_car_rounded, color: Color(0xFFFBBF24)),
            SizedBox(width: 10),
            Text('Driving Credential', style: TextStyle(color: Colors.white, fontSize: 16)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Requirement: Valid International Driving Permit (IDP)',
              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              'Holder Nationality: $countryDisplay',
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
            const SizedBox(height: 6),
            const Text(
              'Status: BTID is not a driving permit. Carry an official IDP matching your home license alongside BTID when renting vehicles in Bali.',
              style: TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close', style: TextStyle(color: Color(0xFF2DD4BF))),
          ),
        ],
      ),
    );
  }
}
