class StatementPrintRequest {
  final int id;
  final String customerCode;
  final String customerName;
  final String reason;
  final String collectorId;
  final String collectorName;
  final String? managerId;
  final String? managerName;
  final String status; // 'PENDING', 'APPROVED', 'REJECTED', 'CONSUMED'
  final DateTime createdAt;
  final DateTime? approvedAt;
  final String? approvedBy;

  const StatementPrintRequest({
    required this.id,
    required this.customerCode,
    this.customerName = '',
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

  factory StatementPrintRequest.fromJson(Map<String, dynamic> json) {
    return StatementPrintRequest(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      customerCode: json['customerCode']?.toString() ?? '',
      customerName: json['customerName']?.toString() ?? '',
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
