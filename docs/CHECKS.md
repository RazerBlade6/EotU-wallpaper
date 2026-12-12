# Check outcomes

The outcome of each numbered check in the risk table in section 6 of `docs/PLAN.md`, run on the development Mac (M5 Pro, macOS 26.7.3). Checks are added here as they are run; M2.6 closes out the rest.

## Check 3: a self-signed certificate is usable by `codesign` without extra trust settings

**Outcome: passed**, on 2026-12-13, at M1.4.

- The certificate "Eye of the Universe Signing" was created in Keychain Access (Certificate Assistant, Self Signed Root, Code Signing, validity 3650 days) and its trust settings were left alone. It expires on 2036-12-09.
- `security find-identity -p codesigning` lists it with the note `CSSMERR_TP_NOT_TRUSTED`; the valid-only form (`-v`) does not list it. `scripts/bundle.sh` therefore looks it up without `-v`.
- `scripts/bundle.sh` signed the inner resource bundle and the app with it, and `codesign --verify --strict` passed on both.
- The signed app launched with the hardened runtime on, and the running process verified against its signature.
- The designated requirement was the same on two builds in a row:
  `identifier "local.eotu.wallpaper" and certificate leaf = H"40013ba38b73c04fcfe2a22afdcb778e864acf22"`.
  Whether the audio permission survives a rebuild on that basis is check 2, run at M2.3.2.
- The first signing shows a keychain dialog asking to let `codesign` use the key; "Always Allow" stops it appearing again.
