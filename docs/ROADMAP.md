# Rozdělto: roadmap

Written 2026-12-12. What was agreed, in order, plus what waits for launch.
The decisions are the user's; "ideas" are not committed.

## Done recently (branch `design-critique-fixes`)

- Partial receipt split (others claim their items later), leave one person out of an "everyone" line.
- Login: email + password and Google, "Zabezpečit účet", "Přihlásit se" on the welcome screen, sign-out for secured accounts.
- App version in the profile sheet; update banner fed by the `app_release` table (download link: Google Drive).
- Read the IBAN from a payment QR image.
- Renamed to Rozdělto; the shared QR message works as a reminder.

## Next, in this order

1. **Split by headcount**: its own option (not mixed into the normal flow) for large groups: enter only how many people share a bill. Needs a short design first: where the option lives, and how it shows in balances when some people have no name.
2. **Foreign currencies**: an expense in EUR/HRK etc. on a trip, settled in CZK. Needs a design first: where the rate comes from, whether it is fixed per expense, which currency a group settles in, and how it stays compatible with older app versions (store the settled CZK amount like the partial-split work does).

## Decided against (for now)

- **Splitting by shares/weights** (couple = 2, child = 0.5): not needed; per-item assignment already covers uneven splits.

## Ideas, not scheduled

- Invite page and privacy policy on the web (Cloudflare Pages) once the domain exists; Google also needs them to publish the sign-in app.
- Recurring expenses (rent, subscriptions).
- Stats per group and categories.
- Receipt photos kept with an expense (paid tier).
- Close/archive a group when settled.
- Push notifications ("Pepa přidal účtenku"): large, later.
- Better on-device receipt reading (ML Kit fallback).

## Before a public launch

- Paid Gemini key with a scan limit per user (the free tier is for testing).
- Privacy policy page; Google Play also requires a way to delete an account.
- Publish the Google sign-in app (it is in Testing, so only listed test users can use Google login).
- Password reset (email needs custom SMTP; Supabase's built-in email is very limited).
- Domain, web page, logo; invite links on the real domain and `assetlinks.json`.
- Play Store: switch the update check in `lib/features/app_update/application/app_update.dart` to Play's own update prompt.

## Known smaller issues (deferred from reviews)

- Login: a failed Google start-up is cached until restart; Google may ask for permission twice; the live check script uses the implicit flow, not PKCE; sign-out sheet can stay "busy" after an unexpected error; every sign-in leaves one anonymous user in Supabase; no repeat-password field (show-password toggle instead).
- Partial split: duplicate identical lines may swap claims on merge; "everyone" set by someone else hides my pieces; CSV export has no row for the unclaimed remainder.
- Slovak PAY by square QR codes are not read by the IBAN import.
