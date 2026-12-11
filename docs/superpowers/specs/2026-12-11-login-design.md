# Login: secure the account with Google or email and password

## Why
The app signs everyone in anonymously. The account lives only on the phone,
so a reinstall or lost phone loses every group (it happened on 2026-12-11,
and groups the person created needed a manual SQL fix). Login lets a person
get the same account back on any phone.

## Goals
- A person can attach **Google** or **email + password** to their existing
  anonymous account. The user id stays the same, so no groups or balances
  move.
- On a new phone (or after a reinstall) they can sign in and see their
  groups again.
- Existing anonymous users are nudged to do it.

## Non-goals (for now)
- Email confirmation and **password reset**. Supabase's built-in email sends
  2 messages per hour to project team members only, so nobody else could
  receive one. Revisit once a domain and an email sender exist.
- Sign out, changing the email or password, deleting the account.
- iOS and Sign in with Apple. Android only.
- Moving the groups of an anonymous account into an existing account.

## Anti-goals
- Never lose data silently: signing into another account must warn when the
  current anonymous account has groups.
- A forgotten password must not be presented as recoverable.

## Design
1. **Where:** a "Zabezpečit účet" sheet, opened from the profile sheet and
   from a nudge card at the top of the group list (shown while the account
   is anonymous; dismissible for a few days, comes back). It shows, once
   secured, the email or Google account in use instead of the form.
2. **Securing an anonymous account:**
   - "Pokračovat přes Google" (primary button): native Google sign-in, then
     `linkIdentityWithIdToken` (Google needs the id token and access token).
   - Email + password form below it: `auth.updateUser(email, password)`
     (no confirmation email, see non-goals). Password minimum 8 characters,
     the email is checked for shape only.
   - After linking, the session is refreshed so the server sees a
     non-anonymous user.
3. **On a new phone:** the welcome screen gets "Už mám účet" (I already have
   an account), which opens a sign-in sheet with Google and email + password
   (`signInWithIdToken`, `signInWithPassword`). Signing in replaces the
   fresh anonymous session; the app clears the local cache and the outbox
   entries of the old session, then loads the account's groups.
4. **Conflicts:** if the Google account or email already belongs to another
   account, linking fails. The app says so and offers "Přihlásit se do něj".
   If the current anonymous account has groups, a warning says they stay with
   the old anonymous account and will not be reachable.
5. **Error copy (Czech):** wrong password, email already used, Google
   cancelled, no connection, each with its own plain message.
6. **Backend interface:** `BackendApi` gains `linkGoogle`,
   `linkEmailPassword`, `signInWithGoogle`, `signInWithPassword` and an
   `accountInfo` (anonymous or not, email, provider). The in-memory test
   backend implements them with the same rules.

## Setup outside the code (the user does these)
- Supabase: turn off "Confirm email"; allow manual linking; enable the Google
  provider with the client ids; minimum password length 8.
- Google Cloud: an OAuth consent screen, a web client (its id is
  `serverClientId`) and an Android client for each signing key (release
  keystore and debug) with their SHA-1.
- I give exact steps and check the settings with the backend smoke test.

## Approaches considered
- **Link to the anonymous account (chosen):** same user id, nothing to move,
  and it's what Supabase supports for anonymous users.
- Create a new account and migrate data with a server function: more code
  and a risk of losing data for no benefit.
- Email code only: needs working email delivery, which doesn't exist yet.

## Constraints
- `supabase_flutter ^2.8` is in use; add `google_sign_in`.
- The Android app id `cz.splitbill.app` must not change.
- Older app versions keep working with anonymous accounts.

## Left to the builder
Exact widgets and wording within the Czech UI style, the nudge's timing, and
how the fake backend models linking.

## Tests
- Fake backend: linking keeps the user id; signing in switches user;
  a taken email or Google account is refused.
- Widget: the nudge appears for anonymous accounts and not for secured ones;
  the sign-in sheet shows the right error messages.
- After signing in as another user, the local cache holds none of the old
  user's groups.
