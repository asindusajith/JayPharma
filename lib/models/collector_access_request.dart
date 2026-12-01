class CollectorAccessRequest {
  final int id;
  final String collectorId;
  final String collectorName;
  final String? managerId;
  final String? managerName;
  final String status; // 'PENDING', 'APPROVED', 'REJECTED'
  final DateTime createdAt;
  final DateTime? approvedAt;
  final String? approvedBy;

  const CollectorAccessRequest({
    required this.id,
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

  factory CollectorAccessRequest.fromJson(Map<String, dynamic> json) {
    return CollectorAccessRequest(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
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
