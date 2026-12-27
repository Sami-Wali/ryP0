# ryP0

The ryP0 catalog client for iOS.

Requires Xcode with the iOS SDK. Open `ryP0.xcodeproj` and select the `ryP0` scheme. Configure your own signing in Xcode for device builds.

Unsigned simulator build:

```sh
xcodebuild -project ryP0.xcodeproj -scheme ryP0 -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

## License

The ryP0 Client source code is licensed under the GNU General Public License,
version 3 only (SPDX: GPL-3.0-only). See [LICENSE](LICENSE).

Third-party artwork, trademarks, and other assets remain subject to their
respective rights and licenses.

## Installer integration

See [Installer Protocol v1](docs/installer-protocol/README.md) for third-party integration.
