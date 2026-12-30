import 'package:equatable/equatable.dart';

class Branch extends Equatable {
  final String id;
  final String branchName;
  final String address;
  final bool isActive;
  final String? createdAt;
  final String? updatedAt;

  const Branch({
    required this.id,
    required this.branchName,
    this.address = '',
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  factory Branch.fromJson(Map<String, dynamic> json) {
    return Branch(
      id: (json['id'] ?? '').toString().trim(),
      branchName: (json['branchName'] ?? json['name'] ?? '').toString().trim(),
      address: (json['address'] ?? '').toString().trim(),
      isActive: json['isActive'] is bool
          ? json['isActive'] as bool
          : (json['active'] is bool ? json['active'] as bool : true),
      createdAt: json['createdAt']?.toString(),
      updatedAt: json['updatedAt']?.toString(),
    );
  }

  @override
  List<Object?> get props => [id, branchName, address, isActive, createdAt, updatedAt];
}
