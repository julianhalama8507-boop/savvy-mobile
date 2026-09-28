/// POL-57 Phase 3 — the transient, in-memory stages of the pre-auth entry
/// flow (`PreAuthScreen`).
///
/// Deliberately not persisted anywhere (no backend write, no local cache):
/// a user who closes the app before finishing account creation safely
/// restarts at [coldOpen] next launch. Kept as its own tiny file so both
/// `PreAuthScreen` and `AuthCardShell` can depend on it without an import
/// cycle between them.
enum PreAuthStage {
  /// The first real unauthenticated product screen.
  coldOpen,

  /// Captures the display name that will become `SessionController
  /// .register`'s `displayName`.
  name,

  /// Captures email + password and performs the real registration call.
  account,

  /// The login-only return path for a user who already has an account.
  existingLogin,
}
