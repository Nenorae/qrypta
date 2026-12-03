// lib/src/core/data/models/btid_credential_model.dart

import 'package:qrypta/src/core/config/app_config.dart';

/// Ringkasan metadata Passive Authentication & PKI non-PII yang disimpan bersama kredensial BTID (K-1 / K-4).
class PassportAuthSummary {
  final String issuingCountry;
  final String paStatus;
  final String dscSerial;
  final String? cscaCountry;
  final String? dscSubject;
  final bool dg1Matched;
  final bool dg2Matched;

  const PassportAuthSummary({
    required this.issuingCountry,
    required this.paStatus,
    required this.dscSerial,
    this.cscaCountry,
    this.dscSubject,
    this.dg1Matched = false,
    this.dg2Matched = false,
  });

  bool get isGenuine => paStatus == 'genuine';
  bool get isUnverifiedNoTrustAnchor => paStatus == 'unverifiedNoTrustAnchor';

  String get displayAuthorityLabel {
    if (isGenuine) {
      final anchor = (cscaCountry != null && cscaCountry!.trim().isNotEmpty)
          ? cscaCountry!.trim()
          : '$issuingCountry CSCA';
      return '$anchor (DSC Valid)';
    }
    if (isUnverifiedNoTrustAnchor) {
      return '$issuingCountry · UNVERIFIED_NO_TRUST_ANCHOR (DSC Valid)';
    }
    return '$issuingCountry · $paStatus';
  }

  Map<String, dynamic> toJson() {
    return {
      'issuingCountry': issuingCountry,
      'paStatus': paStatus,
      'dscSerial': dscSerial,
      if (cscaCountry != null) 'cscaCountry': cscaCountry,
      if (dscSubject != null) 'dscSubject': dscSubject,
      'dg1Matched': dg1Matched,
      'dg2Matched': dg2Matched,
    };
  }

  factory PassportAuthSummary.fromJson(Map<String, dynamic> json) {
    return PassportAuthSummary(
      issuingCountry: json['issuingCountry']?.toString() ?? '',
      paStatus: json['paStatus']?.toString() ?? 'unknown',
      dscSerial: json['dscSerial']?.toString() ?? 'N/A',
      cscaCountry: json['cscaCountry']?.toString(),
      dscSubject: json['dscSubject']?.toString(),
      dg1Matched: json['dg1Matched'] == true,
      dg2Matched: json['dg2Matched'] == true,
    );
  }
}

class BtidCredentialModel {
  final String btidNumber;
  final String fullName;
  final String nationality;
  final String passportMasked;
  final String dob;
  final String docExpiry;
  final String visaType;
  final String arrivalDate;
  final String stayExpiry;
  final String levyStatus;
  final String? levyReceiptRef;
  final String? levyTxHash;
  final String walletAddress;
  final DateTime issuedAt;
  final String? anchorTxHash;
  final String immigrationSource;
  final Map<String, dynamic> liveness;
  final PassportAuthSummary? passportAuthSummary;

  const BtidCredentialModel({
    required this.btidNumber,
    required this.fullName,
    required this.nationality,
    required this.passportMasked,
    required this.dob,
    required this.docExpiry,
    required this.visaType,
    required this.arrivalDate,
    required this.stayExpiry,
    required this.levyStatus,
    this.levyReceiptRef,
    this.levyTxHash,
    required this.walletAddress,
    required this.issuedAt,
    this.anchorTxHash,
    this.immigrationSource = 'self_declared',
    this.liveness = const {
      'mode': 'SIMULATED',
      'verified': false,
    },
    this.passportAuthSummary,
  });

  bool get isLevyPaid => levyStatus.toLowerCase() == 'paid';
  bool get isBiometricVerified => liveness['verified'] == true;
  String get livenessMode => liveness['mode']?.toString() ?? 'SIMULATED';

  int get daysRemaining {
    try {
      final expiryDate = DateTime.parse(stayExpiry);
      final difference = expiryDate.difference(DateTime.now()).inDays;
      return difference < 0 ? 0 : difference;
    } on Object catch (_) {
      return 0;
    }
  }

  BtidCredentialModel copyWith({
    String? btidNumber,
    String? fullName,
    String? nationality,
    String? passportMasked,
    String? dob,
    String? docExpiry,
    String? visaType,
    String? arrivalDate,
    String? stayExpiry,
    String? levyStatus,
    String? levyReceiptRef,
    String? levyTxHash,
    String? walletAddress,
    DateTime? issuedAt,
    String? anchorTxHash,
    String? immigrationSource,
    Map<String, dynamic>? liveness,
    PassportAuthSummary? passportAuthSummary,
  }) {
    return BtidCredentialModel(
      btidNumber: btidNumber ?? this.btidNumber,
      fullName: fullName ?? this.fullName,
      nationality: nationality ?? this.nationality,
      passportMasked: passportMasked ?? this.passportMasked,
      dob: dob ?? this.dob,
      docExpiry: docExpiry ?? this.docExpiry,
      visaType: visaType ?? this.visaType,
      arrivalDate: arrivalDate ?? this.arrivalDate,
      stayExpiry: stayExpiry ?? this.stayExpiry,
      levyStatus: levyStatus ?? this.levyStatus,
      levyReceiptRef: levyReceiptRef ?? this.levyReceiptRef,
      levyTxHash: levyTxHash ?? this.levyTxHash,
      walletAddress: walletAddress ?? this.walletAddress,
      issuedAt: issuedAt ?? this.issuedAt,
      anchorTxHash: anchorTxHash ?? this.anchorTxHash,
      immigrationSource: immigrationSource ?? this.immigrationSource,
      liveness: liveness ?? this.liveness,
      passportAuthSummary: passportAuthSummary ?? this.passportAuthSummary,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'btidNumber': btidNumber,
      'fullName': fullName,
      'nationality': nationality,
      'passportMasked': passportMasked,
      'dob': dob,
      'docExpiry': docExpiry,
      'visaType': visaType,
      'arrivalDate': arrivalDate,
      'stayExpiry': stayExpiry,
      'levyStatus': levyStatus,
      'levyReceiptRef': levyReceiptRef,
      'levyTxHash': levyTxHash,
      'walletAddress': walletAddress,
      'issuedAt': issuedAt.toIso8601String(),
      'anchorTxHash': anchorTxHash,
      'immigrationSource': immigrationSource,
      'liveness': liveness,
      if (passportAuthSummary != null)
        'passportAuthSummary': passportAuthSummary!.toJson(),
    };
  }

  factory BtidCredentialModel.fromJson(Map<String, dynamic> json) {
    final btid = json['btidNumber'] as String?;
    if (btid == null || btid.trim().isEmpty) {
      throw const FormatException('Missing required field: btidNumber');
    }

    final fullName = json['fullName'] as String?;
    if (fullName == null || fullName.trim().isEmpty) {
      throw const FormatException('Missing required field: fullName');
    }

    final dob = json['dob'] as String?;
    if (dob == null || dob.trim().isEmpty) {
      throw const FormatException('Missing required field: dob');
    }

    final docExpiry = json['docExpiry'] as String?;
    if (docExpiry == null || docExpiry.trim().isEmpty) {
      throw const FormatException('Missing required field: docExpiry');
    }

    final nationality = json['nationality'] as String?;
    if (nationality == null || nationality.trim().isEmpty) {
      throw const FormatException('Missing required field: nationality');
    }

    final livenessRaw = json['liveness'];
    Map<String, dynamic> parsedLiveness;
    if (livenessRaw is Map) {
      parsedLiveness = Map<String, dynamic>.from(livenessRaw);
      // Sesuai Golden Rule R4 & Phase 9.3: Mode SIMULATED tidak pernah memiliki verified = true
      if (parsedLiveness['mode']?.toString().toUpperCase() == 'SIMULATED') {
        parsedLiveness['verified'] = false;
      }
    } else {
      parsedLiveness = {
        'mode': (json['livenessMode'] as String? ?? AppConfig.effectiveLivenessMode).toUpperCase(),
        'verified': false,
      };
    }

    final authSummaryRaw = json['passportAuthSummary'];
    final PassportAuthSummary? parsedAuthSummary = authSummaryRaw is Map
        ? PassportAuthSummary.fromJson(Map<String, dynamic>.from(authSummaryRaw))
        : null;

    return BtidCredentialModel(
      btidNumber: btid,
      fullName: fullName,
      nationality: nationality,
      passportMasked: json['passportMasked'] as String? ?? '••••••',
      dob: dob,
      docExpiry: docExpiry,
      visaType: json['visaType'] as String? ?? 'Visit Visa',
      arrivalDate: json['arrivalDate'] as String? ?? '',
      stayExpiry: json['stayExpiry'] as String? ?? '',
      levyStatus: json['levyStatus'] as String? ?? 'unpaid',
      levyReceiptRef: json['levyReceiptRef'] as String?,
      levyTxHash: json['levyTxHash'] as String?,
      walletAddress: json['walletAddress'] as String? ?? '',
      issuedAt: json['issuedAt'] != null
          ? DateTime.tryParse(json['issuedAt'] as String) ?? DateTime.now()
          : DateTime.now(),
      anchorTxHash: json['anchorTxHash'] as String?,
      immigrationSource: json['immigrationSource'] as String? ?? 'self_declared',
      liveness: parsedLiveness,
      passportAuthSummary: parsedAuthSummary,
    );
  }
}
