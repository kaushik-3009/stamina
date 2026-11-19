# Stamina — launch checklist

Things only you can do (accounts, money, passwords). Each step lists exactly
what to run or click. Order matters: 1 → 2 → 3 unblock the signed build; 4–6 can
happen in parallel.

## 0. Reinstall the helper under the new name (now)

The helper label changed `dev.batterytoolkit.helper` → `app.getstamina.helper`.

    make helper

The script removes the old helper automatically. Your charge settings carry
over (the new helper reads the old config file if it has none of its own).

## 1. Xcode first launch (unblocks Shortcuts + widgets)

    sudo xcodebuild -runFirstLaunch

One-time, ~1 minute, no GUI. Check with `xcodebuild -checkFirstLaunchStatus`
(exit code 0 = done).

## 2. Apple Developer Program + Developer ID certificate

1. Enroll at https://developer.apple.com/programs/ ($99/year). Individual is
   fine; approval is usually same-day to 2 days. Your **Team ID** (10 chars)
   is on https://developer.apple.com/account → Membership details.
2. Create the certificate (must be the Account Holder):
   - Keychain Access → Certificate Assistant → *Request a Certificate From a
     Certificate Authority…* → your email, "Saved to disk".
   - https://developer.apple.com/account/resources/certificates → **+** →
     **Developer ID Application** → G2 Sub-CA → upload the CSR → download →
     double-click to install.
   - Verify: `security find-identity -v -p codesigning` shows
     `Developer ID Application: Your Name (TEAMID)`.
3. Back up the certificate + private key: Keychain Access → My Certificates →
   right-click → Export → .p12 with a password. Store it with the license key
   backup.

## 3. Notarization credentials

1. https://account.apple.com → Sign-In and Security → **App-Specific
   Passwords** → generate one named "notarytool".
2. Store it in your keychain (the password is never put in the repo):

       xcrun notarytool store-credentials stamina-notary \
         --apple-id YOUR_APPLE_ID --team-id TEAMID

   (it prompts for the app-specific password).
3. Build, sign, notarize, staple and package:

       SIGN_ID="Developer ID Application: Your Name (TEAMID)" \
       TEAM_ID=TEAMID NOTARY_PROFILE=stamina-notary make release

   Output: `build/release/Stamina-<version>.dmg`. Tell me when you have a Team
   ID and I'll wire it into `ReleaseConfig.swift` permanently.

## 4. Test the real helper install (SMAppService)

Do this on the notarized build — ad-hoc builds are refused by macOS.

    make helper-uninstall

Then open the DMG, drag Stamina to /Applications, launch it, Settings → General
→ *Run setup again…* → **Install helper…** → approve in System Settings →
General → Login Items & Extensions. Check `make` previews or the popover:
charging should show "Held at limit". Report back what the onboarding shows.

## 5. Payments (Pro licenses)

Recommended: **Lemon Squeezy** or **Paddle** — both are *merchant of record*,
so they handle worldwide VAT/GST and invoices for you (Stripe alone does not).

1. Create a store and a product "Stamina Pro" (one-time price, e.g. $9–12).
2. Set up delivery of the key. Two options:
   - **Simplest (start here):** sell, get the order email, run
     `make license EMAIL=buyer@example.com`, email the key. Fine for the
     first few dozen sales.
   - **Automatic:** a small Cloudflare Worker receives the store's
     "order created" webhook, verifies its signature, signs a key with the
     Ed25519 private key (stored as a Worker secret, never in git) and
     emails it. I can write this Worker once the store exists.
3. Put the checkout URL in `LicenseModel.buyURL` (currently example.com).

## 6. Updates (Sparkle)

1. Pick hosting for the appcast + DMGs: GitHub Releases (free) or Cloudflare
   R2/Pages.
2. I'll add Sparkle via SwiftPM and generate keys with Sparkle's
   `generate_keys` (the private key goes in your keychain; back it up like
   the license key — losing it means you can't ship updates).
3. Each release: `make release`, then `generate_appcast` over the DMG folder,
   upload both.

Just tell me where you want to host and I'll do the code side.

## 7. Domain, website, icon

- Domain: check `getstamina.app` / `staminaapp.com` at Cloudflare Registrar (at-cost
  pricing). `.app` forces HTTPS, which is fine.
- Website: one static page (hero, screenshots from `make previews`, pricing,
  download button, privacy note) on Cloudflare Pages — free. I can generate it.
- Icon: I can draw a 1024 px icon in code and produce the `.icns`; or
  commission one (~$100–300 on Dribbble/Fiverr) later.
- Before launch also: a privacy policy (simple: no data leaves the Mac) and
  refund terms (the payment provider asks for both).
