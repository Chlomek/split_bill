import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../../../core/backend/backend_api.dart';
import '../../../core/storage/local_store.dart';
import '../domain/user_profile.dart';

/// The person using this device. The profile's id is the Supabase user id
/// (anonymous sign-in). The name is saved on the server too, so friends see
/// it; the IBAN stays on the phone.
class ProfileRepository {
  static const String _ibanKey = 'user_iban';

  final BackendApi _api;
  final LocalStore _store;
  final FlutterSecureStorage _secureStorage;

  ProfileRepository(this._api, this._store, this._secureStorage);

  /// Returns null until the user has entered a name (guest onboarding).
  Future<UserProfile?> getProfile() async => _store.profile;

  /// Creates the guest profile on first call, renames it afterwards.
  Future<UserProfile> saveName(String name) async {
    final userId = await _api.ensureSignedIn();
    await _api.rpc('rename_me', {'p_display_name': name});
    final existing = _store.profile;
    final profile = UserProfile(
      id: userId,
      email: existing?.email ?? '',
      name: name,
      createdAt: existing?.createdAt ?? DateTime.now(),
    );
    _store.profile = profile;
    await _store.save();
    return profile;
  }

  // The IBAN deliberately lives in the platform keystore/keychain and is
  // never written to the JSON document or sent anywhere.
  Future<String?> getIban() => _secureStorage.read(key: _ibanKey);

  /// Stores the IBAN on this device only; null or empty removes it.
  Future<void> setIban(String? iban) async {
    if (iban == null || iban.isEmpty) {
      await _secureStorage.delete(key: _ibanKey);
    } else {
      await _secureStorage.write(key: _ibanKey, value: iban);
    }
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(
    ref.watch(backendApiProvider),
    ref.watch(localStoreProvider),
    const FlutterSecureStorage(),
  ),
);
