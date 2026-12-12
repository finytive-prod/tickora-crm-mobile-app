import 'package:dartz/dartz.dart';
import 'package:crm_mobile/core/error/failure.dart';
import 'package:crm_mobile/repositories/settings_repository.dart';

class UpdateLeadSourceUseCase {
  final SettingsRepository repository;

  UpdateLeadSourceUseCase(this.repository);

  Future<Either<Failure, void>> call(
    String id,
    Map<String, dynamic> sourceData,
  ) async {
    return await repository.updateLeadSource(id, sourceData);
  }
}
