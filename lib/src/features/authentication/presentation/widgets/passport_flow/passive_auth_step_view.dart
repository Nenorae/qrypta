// lib/src/features/authentication/presentation/widgets/passport_flow/passive_auth_step_view.dart

import 'package:flutter/material.dart';
import 'package:qrypta/src/core/config/theme/app_colors.dart';
import 'package:qrypta/src/core/utils/mrz_parser.dart';
import 'package:qrypta/src/features/authentication/data/nfc/dg2_parser.dart';
import 'package:qrypta/src/features/authentication/domain/models/nfc_passport_models.dart';

/// Tampilan tahap verifikasi Passive Authentication kriptografis (Phase 8.2 & DG2 Fase 4).
class PassiveAuthStepView extends StatelessWidget {
  final PassiveAuthResult? passiveAuthResult;
  final PassportChipData? chipData;
  final MrzParseResult mrzResult;
  final VoidCallback onShowSecurityDetails;
  final VoidCallback onContinueToLiveness;

  const PassiveAuthStepView({
    super.key,
    required this.passiveAuthResult,
    required this.chipData,
    required this.mrzResult,
    required this.onShowSecurityDetails,
    required this.onContinueToLiveness,
  });

  @override
  Widget build(BuildContext context) {
    final pa = passiveAuthResult;
    final bool dg1Matched = pa?.dgHashesMatched[1] == true;
    final bool dg2Matched = pa?.dgHashesMatched[2] == true;
    final bool expectsDg2 =
        (chipData?.rawDg2 != null) || (pa?.dgHashesMatched.containsKey(2) == true);
    final bool dgMatched = dg1Matched && (!expectsDg2 || dg2Matched);
    final bool sigValid = pa != null &&
        pa.status != PassiveAuthStatus.signatureInvalid &&
        pa.status != PassiveAuthStatus.parseError;
    final bool isGenuine = pa?.isGenuine == true;
    final bool isUnverifiedAnchor =
        pa?.status == PassiveAuthStatus.unverifiedNoTrustAnchor;

    final String dgHashSubtitle;
    if (dg1Matched && dg2Matched) {
      dgHashSubtitle = 'DG1 & DG2 hashes matched SOD (${pa?.hashAlgorithm ?? "SHA-256"})';
    } else if (dg1Matched && !expectsDg2) {
      dgHashSubtitle = 'DG1 hash matched SOD (${pa?.hashAlgorithm ?? "SHA-256"})';
    } else if (dg1Matched && !dg2Matched) {
      dgHashSubtitle = 'DG1 matched, DG2 hash verification failed';
    } else {
      dgHashSubtitle = 'DG1/DG2 hash verification failed';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        const Text(
          'Passive Authentication (ICAO Doc 9303)',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: 17,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Cryptographically verifying passport chip signatures against ICAO PKD',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.65),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 12),

        // Bukti Foto Chip (DG2) + Rantai Kepercayaan 4-Node PKI
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (chipData != null) ...[
                  _buildChipVerificationProofCard(
                    chipData: chipData!,
                    pa: pa,
                    dg1Matched: dg1Matched,
                    dg2Matched: dg2Matched,
                    expectsDg2: expectsDg2,
                  ),
                  const SizedBox(height: 14),
                ],
                _buildTrustChainNode(
                  title: 'ePassport chip',
                  subtitle: 'ISO 14443 contactless microchip intact',
                  isDone: chipData != null,
                ),
                _buildTrustChainConnector(dgMatched),
                _buildTrustChainNode(
                  title: 'Signed passport data',
                  subtitle: dgHashSubtitle,
                  isDone: dgMatched,
                ),
                _buildTrustChainConnector(sigValid),
                _buildTrustChainNode(
                  title: 'Document signer certificate',
                  subtitle: sigValid
                      ? 'DSC signature validated (${pa.signatureAlgorithm})'
                      : 'DSC signature validation failed',
                  isDone: sigValid,
                ),
                _buildTrustChainConnector(isGenuine || isUnverifiedAnchor),
                _buildTrustChainNode(
                  title: 'Country trust authority',
                  subtitle: isGenuine
                      ? '${pa?.cscaCountry ?? mrzResult.nationality} Master List CSCA verified'
                      : (isUnverifiedAnchor
                          ? 'Root CSCA for ${mrzResult.nationality} unverified in local trust store (UNVERIFIED_NO_TRUST_ANCHOR)'
                          : 'Trust anchor verification failed'),
                  isDone: isGenuine || isUnverifiedAnchor,
                  isWarning: isUnverifiedAnchor,
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 12),

        OutlinedButton.icon(
          onPressed: onShowSecurityDetails,
          style: OutlinedButton.styleFrom(
            foregroundColor: const Color(0xFFA78BFA),
            side: const BorderSide(color: Color(0xFFA78BFA)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          icon: const Icon(Icons.info_outline_rounded, size: 18),
          label: const Text('Security details'),
        ),
        const SizedBox(height: 12),

        SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: onContinueToLiveness,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.accent,
              foregroundColor: const Color(0xFF0A0F1D),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                Text(
                  'Continue to face check (Simulated)',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(width: 8),
                Icon(Icons.face_retouching_natural_rounded, size: 20),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }

  Widget _buildTrustChainNode({
    required String title,
    required String subtitle,
    required bool isDone,
    bool isWarning = false,
  }) {
    Color borderColor;
    Color iconColor;
    IconData iconData;

    if (isWarning) {
      borderColor = const Color(0xFFF59E0B).withValues(alpha: 0.6);
      iconColor = const Color(0xFFF59E0B);
      iconData = Icons.warning_amber_rounded;
    } else if (isDone) {
      borderColor = const Color(0xFF2DD4BF).withValues(alpha: 0.5);
      iconColor = const Color(0xFF2DD4BF);
      iconData = Icons.check_circle_rounded;
    } else {
      borderColor = Colors.white12;
      iconColor = Colors.white24;
      iconData = Icons.radio_button_unchecked;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF131D2D),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(iconData, color: iconColor, size: 20),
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
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChipVerificationProofCard({
    required PassportChipData chipData,
    required PassiveAuthResult? pa,
    required bool dg1Matched,
    required bool dg2Matched,
    required bool expectsDg2,
  }) {
    final bool isGenuine = pa?.isGenuine == true;
    final bool isUnverifiedAnchor =
        pa?.status == PassiveAuthStatus.unverifiedNoTrustAnchor;
    final String paStatusLabel = pa == null
        ? 'PENDING'
        : (isGenuine
            ? 'CHIP VERIFIED · GENUINE'
            : (isUnverifiedAnchor
                ? 'UNVERIFIED_NO_TRUST_ANCHOR'
                : 'FAILED · INTEGRITY COMPROMISED'));
    final Color statusColor = isGenuine
        ? const Color(0xFF2DD4BF)
        : (isUnverifiedAnchor ? const Color(0xFFF59E0B) : Colors.redAccent);

    final String formatLabel;
    if (chipData.faceImageFormat.isJpeg2000 && chipData.hasDisplayableFacePhoto) {
      formatLabel = 'JPEG 2000 -> PNG';
    } else if (chipData.faceImageFormat != PassportFaceImageFormat.unknown) {
      formatLabel = chipData.faceImageFormat.label;
    } else {
      formatLabel = 'DG2';
    }

    return Container(
      key: const Key('passport_chip_verification_proof_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF101929),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: statusColor.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_outlined, color: Color(0xFF2DD4BF), size: 16),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  'Passport Chip Verification Proof',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: statusColor.withValues(alpha: 0.5)),
                ),
                child: Text(
                  paStatusLabel,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildChipPhotoSlot(chipData),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chipData.chipMrz.fullName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${chipData.chipMrz.nationality} · ${chipData.chipMrz.passportMasked}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 11,
                        fontFamily: 'Courier',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'DOB: ${chipData.chipMrz.birthDateFormatted} · Exp: ${chipData.chipMrz.expiryDateFormatted}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 10,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      children: [
                        if (chipData.dg2ByteLength > 0)
                          _buildProofBadge(
                            '$formatLabel · ${(chipData.dg2ByteLength / 1024).toStringAsFixed(1)} KB',
                            const Color(0xFFA78BFA),
                          ),
                        if (chipData.faceWidth != null && chipData.faceHeight != null)
                          _buildProofBadge(
                            '${chipData.faceWidth}×${chipData.faceHeight} px',
                            const Color(0xFF94A3B8),
                          ),
                        _buildProofBadge(
                          '${chipData.readDurationMs} ms',
                          const Color(0xFF94A3B8),
                        ),
                        _buildProofBadge(
                          dg1Matched ? 'DG1 Hash ✅' : 'DG1 Hash ❌',
                          dg1Matched ? const Color(0xFF2DD4BF) : Colors.redAccent,
                        ),
                        if (expectsDg2)
                          _buildProofBadge(
                            dg2Matched ? 'DG2 Hash ✅' : 'DG2 Hash ❌',
                            dg2Matched ? const Color(0xFF2DD4BF) : Colors.redAccent,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (chipData.faceDecodeError != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('dg2_decode_diagnostic_banner'),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1A0F),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFF59E0B),
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Foto DG2 tidak dapat dirender: ${chipData.faceDecodeError}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.8),
                        fontSize: 10,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChipPhotoSlot(PassportChipData chipData) {
    if (chipData.hasDisplayableFacePhoto) {
      return Container(
        width: 72,
        height: 96,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: const Color(0xFF2DD4BF).withValues(alpha: 0.6),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Image.memory(
            chipData.displayableFaceImageBytes!,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) {
              return const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: Color(0xFFF59E0B),
                  size: 26,
                ),
              );
            },
          ),
        ),
      );
    }

    if (chipData.faceDecodeError != null) {
      return Container(
        width: 72,
        height: 96,
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: const Color(0xFF1E1A0F),
          border: Border.all(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: const [
            Icon(
              Icons.broken_image_outlined,
              color: Color(0xFFF59E0B),
              size: 24,
            ),
            SizedBox(height: 4),
            Text(
              'Decode Error',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Color(0xFFF59E0B),
                fontSize: 9,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      width: 72,
      height: 96,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        color: const Color(0xFF131D2D),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.contactless_rounded,
            color: Colors.white.withValues(alpha: 0.45),
            size: 24,
          ),
          const SizedBox(height: 4),
          Text(
            'No DG2',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 9,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProofBadge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.4), width: 0.7),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildTrustChainConnector(bool isDone) {
    return Center(
      child: Container(
        width: 2,
        height: 12,
        color: isDone ? const Color(0xFF2DD4BF) : Colors.white12,
      ),
    );
  }
}
