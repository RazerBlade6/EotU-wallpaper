# Signing: a free self-made certificate

The app is signed with a self-signed code-signing certificate that the user creates once in Keychain Access. This gives the app a stable identity, so the audio permission should survive rebuilds and updates. Rejected: ad-hoc signing (macOS forgets the permission on every rebuild) and a paid Apple Developer account (US$99 a year, notarised).

## Consequences

- The friend's Mac still treats the app as unverified: they must use "Open Anyway" in System Settings the first time they open each version.
- That permission survives across builds with a self-signed certificate is expected but not confirmed by Apple; to be verified early.
