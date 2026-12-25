# macOS distribution checklist

## Before signing

1. Review the complete source diff, including new files. Start from a clean checkout of the intended commit. A local build can include uncommitted changes.
2. Set the marketing version and increment the build number in `Assets/Info.plist`. Keep the existing bundle identifier. The shell reads its terminal version from the bundle.
3. Run `Scripts/verify.sh --desktop` and the benchmark in [Development](Development.md). Check the local archive with `Scripts/package.sh --local`. Record the commit, compiler, architecture, OS, test results and remaining exceptions.
4. Test an upgrade with a disposable account. Check workspace recovery, closing busy panes, keyboard focus, project search, large diffs, sleep and wake, and tmux reattachment. Check the minimum supported macOS and each architecture being distributed. The default build produces a single architecture.
5. With authorized test credentials, verify Keychain save, replacement and removal, one real Saturn response and cancellation, and an SSH connection to a test host. Check the remote meter channel and disconnect confirmation. The automated checks do not perform those live operations.

## Signing and notarization

Use a release Mac with a Developer ID Application certificate and private key. Set `SIGN_IDENTITY` to that identity and `NOTARY_PROFILE` to an existing notarytool Keychain profile. Follow [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Never put credentials in the repository or CI logs.

```sh
SIGN_IDENTITY="$SIGN_IDENTITY" ./build.sh
Scripts/package.sh --submission
```

The submission check requires a timestamped Developer ID Application signature and hardened runtime. Test that signed app, including syntax highlighting and the shell. The next command sends the archive to Apple. Use the exact submission archive path printed by the packaging step.

```sh
xcrun notarytool submit "$SUBMISSION_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
```

Continue only after Apple returns **Accepted**. Use the same app bundle without rebuilding it.

```sh
xcrun stapler staple .build/phoshor.app
Scripts/package.sh --release
```

Release packaging validates the stapled ticket and Gatekeeper assessment, then extracts the archive and checks the app against the original. Retain the release zip, checksum, submission ID and previous accepted build. Test the downloaded archive on a clean Mac before publishing. Only distribute the archive ending in `-release.zip`. No packaging command uploads or publishes an artifact.

## Rollback

Quit phoshor after saving work and stopping or detaching jobs. Put the previous accepted app back in Applications. Verify that it can read the workspace, open a fresh shell and search files. Preserve user preferences and Keychain items during rollback.
