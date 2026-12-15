class DeliveryAssignment {
  final int id;
  final int truckSheetId;
  final String sheetCode;
  final String driverName;
  final String routeName;
  final String vehicleNumber;
  final int rowNo;
  final String invoiceNo;
  final String customerCode;
  final String customerName;
  final String remarks;
  final String town;
  final double invoiceAmount;
  final String collectorId;
  final String collectorName;
  final String deliveryDate;
  final String deliveryStatus; // AWAITING_ACTION, SCANNED_UPLOADED, DELIVERED_NO_PROOF, NOT_DELIVERED, SCAN_UPLOAD_ERROR, AUTHORISED_EXCEPTION, REMOVED_BY_ADMIN
  final String verificationStatus; // PENDING, OCR_MATCHED, MANUAL_VERIFICATION_REQUESTED, MANUALLY_AUTHORIZED, MISMATCH_BLOCKED
  final String? ocrDetectedInvoiceNo;
  final String? driveFileId;
  final String? driveFileName;
  final String? driveViewUrl;
  final String? statusNotes;
  final String? exceptionReason;
  final String? authorizedBy;
  final DateTime updatedAt;
  final DateTime? uploadedAt;

  const DeliveryAssignment({
    required this.id,
    required this.truckSheetId,
    required this.sheetCode,
    required this.driverName,
    required this.routeName,
    required this.vehicleNumber,
    required this.rowNo,
    required this.invoiceNo,
    required this.customerCode,
    required this.customerName,
    required this.remarks,
    required this.town,
    required this.invoiceAmount,
    required this.collectorId,
    required this.collectorName,
    required this.deliveryDate,
    required this.deliveryStatus,
    required this.verificationStatus,
    this.ocrDetectedInvoiceNo,
    this.driveFileId,
    this.driveFileName,
    this.driveViewUrl,
    this.statusNotes,
    this.exceptionReason,
    this.authorizedBy,
    required this.updatedAt,
    this.uploadedAt,
  });

  bool get isUploaded => deliveryStatus == 'SCANNED_UPLOADED';
  bool get isRemoved => deliveryStatus == 'REMOVED_BY_ADMIN';
  bool get isPendingManualVerification => verificationStatus == 'MANUAL_VERIFICATION_REQUESTED';

  factory DeliveryAssignment.fromJson(Map<String, dynamic> json) {
    return DeliveryAssignment(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      truckSheetId: json['truckSheetId'] is int ? json['truckSheetId'] : int.tryParse(json['truckSheetId']?.toString() ?? '0') ?? 0,
      sheetCode: json['sheetCode']?.toString() ?? '',
      driverName: json['driverName']?.toString() ?? '',
      routeName: json['routeName']?.toString() ?? '',
      vehicleNumber: json['vehicleNumber']?.toString() ?? '',
      rowNo: json['rowNo'] is int ? json['rowNo'] : int.tryParse(json['rowNo']?.toString() ?? '0') ?? 0,
      invoiceNo: json['invoiceNo']?.toString() ?? '',
      customerCode: json['customerCode']?.toString() ?? '',
      customerName: json['customerName']?.toString() ?? '',
      remarks: json['remarks']?.toString() ?? '',
      town: json['town']?.toString() ?? '',
      invoiceAmount: (json['invoiceAmount'] as num?)?.toDouble() ?? 0.0,
      collectorId: json['collectorId']?.toString() ?? '',
      collectorName: json['collectorName']?.toString() ?? '',
      deliveryDate: json['deliveryDate']?.toString() ?? '',
      deliveryStatus: json['deliveryStatus']?.toString() ?? 'AWAITING_ACTION',
      verificationStatus: json['verificationStatus']?.toString() ?? 'PENDING',
      ocrDetectedInvoiceNo: json['ocrDetectedInvoiceNo']?.toString(),
      driveFileId: json['driveFileId']?.toString(),
      driveFileName: json['driveFileName']?.toString(),
      driveViewUrl: json['driveViewUrl']?.toString(),
      statusNotes: json['statusNotes']?.toString(),
      exceptionReason: json['exceptionReason']?.toString(),
      authorizedBy: json['authorizedBy']?.toString(),
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
      uploadedAt: json['uploadedAt'] != null
          ? DateTime.tryParse(json['uploadedAt'].toString())
          : null,
    );
  }
}

class ReconciliationSummary {
  final int total;
  final int scanned;
  final int deliveredNoProof;
  final int notDelivered;
  final int errors;
  final int awaiting;
  final int exceptions;
  final int removed;
  final int manualPending;

  const ReconciliationSummary({
    this.total = 0,
    this.scanned = 0,
    this.deliveredNoProof = 0,
    this.notDelivered = 0,
    this.errors = 0,
    this.awaiting = 0,
    this.exceptions = 0,
    this.removed = 0,
    this.manualPending = 0,
  });

  factory ReconciliationSummary.fromJson(Map<String, dynamic> json) {
    return ReconciliationSummary(
      total: (json['total'] as num?)?.toInt() ?? 0,
      scanned: (json['scanned'] as num?)?.toInt() ?? 0,
      deliveredNoProof: (json['deliveredNoProof'] as num?)?.toInt() ?? 0,
      notDelivered: (json['notDelivered'] as num?)?.toInt() ?? 0,
      errors: (json['errors'] as num?)?.toInt() ?? 0,
      awaiting: (json['awaiting'] as num?)?.toInt() ?? 0,
      exceptions: (json['exceptions'] as num?)?.toInt() ?? 0,
      removed: (json['removed'] as num?)?.toInt() ?? 0,
      manualPending: (json['manualPending'] as num?)?.toInt() ?? 0,
    );
  }
}

class ParsedTruckSheetRow {
  final int rowNo;
  final String invoiceNo;
  final String customerCode;
  final String customerName;
  final String remarks;
  final String town;
  final double invoiceAmount;
  final String? collectorName;

  const ParsedTruckSheetRow({
    required this.rowNo,
    required this.invoiceNo,
    this.customerCode = '',
    required this.customerName,
    this.remarks = '',
    this.town = '',
    this.invoiceAmount = 0.0,
    this.collectorName,
  });

  Map<String, dynamic> toJson() => {
        'rowNo': rowNo,
        'invoiceNo': invoiceNo,
        'customerCode': customerCode,
        'customerName': customerName,
        'remarks': remarks,
        'town': town,
        'invoiceAmount': invoiceAmount,
        'collectorName': collectorName,
      };

  factory ParsedTruckSheetRow.fromJson(Map<String, dynamic> json) {
    return ParsedTruckSheetRow(
      rowNo: (json['rowNo'] as num?)?.toInt() ?? 0,
      invoiceNo: json['invoiceNo']?.toString() ?? '',
      customerCode: json['customerCode']?.toString() ?? '',
      customerName: json['customerName']?.toString() ?? '',
      remarks: json['remarks']?.toString() ?? '',
      town: json['town']?.toString() ?? '',
      invoiceAmount: (json['invoiceAmount'] as num?)?.toDouble() ?? 0.0,
      collectorName: json['collectorName']?.toString(),
    );
  }
}

class ParsedTruckSheet {
  final String deliveryDate;
  final String driverName;
  final String? collectorId;
  final String collectorName;
  final String routeName;
  final String vehicleNumber;
  final int totalOutlets;
  final int totalOrders;
  final double totalValue;
  final List<ParsedTruckSheetRow> rows;

  const ParsedTruckSheet({
    required this.deliveryDate,
    this.driverName = '',
    this.collectorId,
    required this.collectorName,
    this.routeName = '',
    this.vehicleNumber = '',
    this.totalOutlets = 0,
    this.totalOrders = 0,
    this.totalValue = 0.0,
    this.rows = const [],
  });

  factory ParsedTruckSheet.fromJson(Map<String, dynamic> json) {
    final rawRows = (json['rows'] as List<dynamic>?) ?? const [];
    return ParsedTruckSheet(
      deliveryDate: json['deliveryDate']?.toString() ?? '',
      driverName: json['driverName']?.toString() ?? '',
      collectorId: json['collectorId']?.toString(),
      collectorName: json['collectorName']?.toString() ?? '',
      routeName: json['routeName']?.toString() ?? '',
      vehicleNumber: json['vehicleNumber']?.toString() ?? '',
      totalOutlets: (json['totalOutlets'] as num?)?.toInt() ?? 0,
      totalOrders: (json['totalOrders'] as num?)?.toInt() ?? 0,
      totalValue: (json['totalValue'] as num?)?.toDouble() ?? 0.0,
      rows: rawRows.map((e) => ParsedTruckSheetRow.fromJson(e as Map<String, dynamic>)).toList(),
    );
  }
}
