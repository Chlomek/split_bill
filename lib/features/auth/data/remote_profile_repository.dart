import '../../../core/backend/backend_api.dart';
import '../domain/user_profile.dart';
import 'profile_repository.dart';

/// The profile's id is the Supabase user id (anonymous sign-in). The name
/// is saved on the server too, so friends see it; the IBAN stays on the
/// phone as before.
class RemoteProfileRepository extends LocalProfileRepository {
  final BackendApi _api;

  RemoteProfileRepository(this._api, super.store, super.secureStorage);

  @override
  Future<UserProfile> saveName(String name) async {
    final userId = await _api.ensureSignedIn();
    await _api.rpc('rename_me', {'p_display_name': name});
    final existing = await getProfile();
    final profile = UserProfile(
      id: userId,
      email: existing?.email ?? '',
      name: name,
      createdAt: existing?.createdAt ?? DateTime.now(),
    );
    await saveProfile(profile);
    return profile;
  }
}
