class ReceiptReprintRequest {
  final int id;
  final String receiptNo;
  final String customerName;
  final double receiptAmount;
  final String copyMode;
  final String reason;
  final String collectorId;
  final String collectorName;
  final String? managerId;
  final String? managerName;
  final String status; // 'PENDING', 'APPROVED', 'REJECTED', 'CONSUMED'
  final DateTime createdAt;
  final DateTime? approvedAt;
  final String? approvedBy;

  const ReceiptReprintRequest({
    required this.id,
    required this.receiptNo,
    this.customerName = '',
    this.receiptAmount = 0.0,
    this.copyMode = 'all',
    this.reason = '',
    required this.collectorId,
    required this.collectorName,
    this.managerId,
    this.managerName,
    this.status = 'PENDING',
    required this.createdAt,
    this.approvedAt,
    this.approvedBy,
  });

  bool get isPending => status.toUpperCase() == 'PENDING';
  bool get isApproved => status.toUpperCase() == 'APPROVED';
  bool get isRejected => status.toUpperCase() == 'REJECTED';

  factory ReceiptReprintRequest.fromJson(Map<String, dynamic> json) {
    return ReceiptReprintRequest(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      receiptNo: json['receiptNo']?.toString() ?? '',
      customerName: json['customerName']?.toString() ?? '',
      receiptAmount: (json['receiptAmount'] is num)
          ? (json['receiptAmount'] as num).toDouble()
          : double.tryParse(json['receiptAmount']?.toString() ?? '0') ?? 0.0,
      copyMode: json['copyMode']?.toString() ?? 'all',
      reason: json['reason']?.toString() ?? '',
      collectorId: json['collectorId']?.toString() ?? '',
      collectorName: json['collectorName']?.toString() ?? '',
      managerId: json['managerId']?.toString(),
      managerName: json['managerName']?.toString(),
      status: json['status']?.toString() ?? 'PENDING',
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now()
          : DateTime.now(),
      approvedAt: json['approvedAt'] != null
          ? DateTime.tryParse(json['approvedAt'].toString())
          : null,
      approvedBy: json['approvedBy']?.toString(),
    );
  }
}
