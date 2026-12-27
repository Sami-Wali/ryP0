# ryP0 Installer Protocol v1

This protocol allows cooperating third-party containers and signing apps to appear in ryP0's install menus without a new ryP0 build for every provider.

## Provider setup

1. Choose your own lowercase reverse-DNS identifier (for example, `com.example.installer`).
2. Register that exact identifier as a custom URL scheme in your iOS app's `CFBundleURLTypes`. Implement the `install` hostname.
3. Add a **Connect to ryP0** button using the example adapter in [ProviderIntegration.swift](ProviderIntegration.swift). ryP0 requests user approval before storing the registration. An already approved registration is retained across app restarts.
4. Handle the incoming install URL with your own supported installer/signing implementation and confirmation UI.

### Registration

```text
ryp0://installer-register?v=1&id=com.example.installer&name=Example%20Installer&formats=ipa
```

Use `ryp0-admin://` for the separate Admin variant. Query item values must be percent encoded by URLComponents. The four exact fields are:

| Field | Value |
| --- | --- |
| v | 1 |
| id | Unique lowercase reverse-DNS scheme with at least three segments |
| name | User-facing provider name (1–60 characters) |
| formats | Comma-separated supported package formats: ipa, tipa, or ipa,tipa |

### Optional container host discovery

If your host already controls a guest's launch environment, supply `RYP0_INSTALLER_REGISTRATION_URL` with the registration URL appropriate to that guest. On launch ryP0 reads that single value and prompts to connect. This is a cooperative host contract, not an iOS system-wide app inventory API.

### Install handoff

When the user selects your provider, ryP0 opens a URL like:

```text
com.example.installer://install?v=1&url=https%3A%2F%2Fexample.com%2Fapp.ipa&format=ipa
```

Parse with URLComponents. Only HTTPS package URLs without embedded credentials are accepted. Validate the received package independently, show confirmation, and use your supported installation flow. A successful URL open is not proof of an installation. No callback, credentials, container filesystem access, or signing privilege is granted by this protocol.

### Registration management and limits

The user can disconnect a provider in Settings → Connected Installers. Registration is not proof of identity or current installation; custom schemes can be claimed by other apps. Do not silently download or install in response to a URL. If the provider no longer opens, reconnect or disconnect it. On stock iOS, unknown schemes cannot be reliably probed with canOpenURL without declaring them in advance; the protocol uses explicit registration and user-initiated open instead. Each third-party developer must implement this contract. Existing built-in integrations are unchanged.

The example adapter follows this repository's license. The protocol itself can be implemented independently without copying the example code.
