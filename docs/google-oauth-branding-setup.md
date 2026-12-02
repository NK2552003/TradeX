# Google Sign-In Branding & First-Party OIDC Setup (AlphaJournal)

This guide explains how to display **AlphaJournal** (app name, logo, and verified domain/policy links) on Google's Sign-In consent screen instead of the raw Supabase project subdomain (`<project-ref>.supabase.co`), **without** needing the paid Supabase Custom Domain add-on.

## Why `<project-ref>.supabase.co` appeared

1. **Supabase-brokered OAuth redirect**: Calling `supabase.auth.signInWithOAuth(OAuthProvider.google)` routes Google through `https://<project-ref>.supabase.co/auth/v1/callback`.
2. **Unverified / unbranded Google Auth Platform screen**: Until Google Cloud **Branding** (App Name, 120×120 Logo, Homepage, Privacy Policy, Terms of Service) is configured and **Brand Verification** is approved for **External / In Production**, Google hides the app name and logo and displays the callback hostname instead.

> **Note on "App description"**: Google's `accounts.google.com` sign-in screen only displays your **App Name**, **App Logo**, **Support Email**, **Homepage**, **Privacy Policy**, and **Terms of Service** links — Google does not render a free-form description paragraph on its consent page. Google's verification crawler reads your app description from `https://alphajournal.in/` to verify your brand.

---

## Step 1: Configure Google Auth Platform Branding

Open **Google Cloud Console → Google Auth Platform → Branding** for the OAuth client connected to AlphaJournal and set:

| Field | Required value |
| --- | --- |
| **App name** | `AlphaJournal` |
| **User support email** | `alphajournalin@gmail.com` |
| **App logo** | Upload `web/icons/google-oauth-logo-120.png` (120×120 px PNG, 15.8 KB) |
| **Application home page** | `https://alphajournal.in` |
| **Application privacy policy link** | `https://alphajournal.in/help/privacy` |
| **Application terms of service link** | `https://alphajournal.in/help/terms` |
| **Authorized domains** | `alphajournal.in` |
| **Developer contact email** | `alphajournalin@gmail.com` |

### Domain ownership & publishing

1. Verify `alphajournal.in` in **Google Search Console** using the same Google account that owns the Google Cloud project.
2. In **Google Auth Platform → Audience**, switch **Publishing status** from *Testing* to **In production**.
3. In **Google Auth Platform → Verification Center**, submit **Brand Verification** (required whenever an App Logo is uploaded).
   - Deploy the updated `web/index.html` and `worker/index.js` first: they serve exact `AlphaJournal` titles, logo, product & Google Sign-In description, and crawler-readable HTML for `/help/privacy` and `/help/terms`.

---

## Step 2: Enable First-Party Web Google OIDC (`alphajournal.in/auth/callback`)

AlphaJournal supports first-party web Google OpenID Connect (`GoogleDirectOAuthService`) with a 256-bit CSRF `state` and SHA-256 `nonce` verified by Supabase Auth (`signInWithIdToken`) — no client secret in the frontend and no need to enable "Skip nonce check".

### 2A. Add Authorized Redirect URIs in Google Cloud Console

Open **Google Cloud Console → Google Auth Platform → Clients → Web application client** and add:

- **Authorized JavaScript origins**:
  - `https://alphajournal.in`
  - `https://app.alphajournal.in`
  - `https://community.alphajournal.in`
  - `https://affiliate.alphajournal.in`
  - `https://admin.alphajournal.in`
- **Authorized redirect URIs** (keep your existing Supabase callback URI for mobile/desktop fallback and connected-account linking):
  - `https://alphajournal.in/auth/callback`
  - `https://app.alphajournal.in/auth/callback`
  - `https://community.alphajournal.in/auth/callback`
  - `https://affiliate.alphajournal.in/auth/callback`
  - `https://admin.alphajournal.in/auth/callback`
  - `https://<your-project-ref>.supabase.co/auth/v1/callback` *(keep existing)*

### 2B. Set the public Web Client ID in build configuration

Add the **public** Google OAuth 2.0 Web Client ID (the same `Client ID` already configured in **Supabase Dashboard → Authentication → Providers → Google**) to your build environment / Cloudflare environment variables:

```env
GOOGLE_WEB_CLIENT_ID=<your-public-google-web-client-id>.apps.googleusercontent.com
GOOGLE_DIRECT_OAUTH_ENABLED=true
```

> **Security rule**: Never place `GOOGLE_CLIENT_SECRET` in `.env`, `assets/config/client.env`, Cloudflare Pages build variables, or Flutter `--dart-define`. Keep the client secret exclusively inside Supabase Auth provider settings.

### 2C. Rebuild & deploy web bundle

```bash
python3 scripts/prepare_client_config.py
flutter build web --release
```

When `GOOGLE_WEB_CLIENT_ID` is unset (or on preview hosts / native apps), AlphaJournal automatically falls back to `supabase.auth.signInWithOAuth(OAuthProvider.google)`.

---

## Optional Alternative: Supabase Custom Domain

If you also want `<project-ref>.supabase.co` replaced in native mobile in-app browser flows and Supabase REST/Realtime URLs, you can enable the paid **Supabase Custom Domain** add-on (for example `auth.alphajournal.in`) in Supabase Dashboard, add the DNS CNAME in Cloudflare, and update `SUPABASE_URL`.
