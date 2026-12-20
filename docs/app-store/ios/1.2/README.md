# Mac Companion for iOS and iPadOS 1.2

On December 20, 2026 the [iOS draft](https://appstoreconnect.apple.com/apps/6819496840/distribution/ios/version/inflight)
was saved in **Prepare for Submission** with **manual release**. The attached
[build 258](https://appstoreconnect.apple.com/apps/6819496840/testflight/ios/c791f87d-31af-43e1-a194-51c57b738946/metadata)
uses the production High Performance configuration. Its source tree matches
the merge of [PR 107](https://github.com/Jenny-Media/MacCompanion/pull/107).
The public version at preparation time was 1.1.5 (205).

The English (U.S.) description, promotional text, What's New and review notes
in [en-US](en-US/) matched the saved fields after reload. The name, subtitle,
keywords, review contact and existing artwork were retained. The screenshot
composition list carries forward the previous plan. No new artwork was uploaded.

The [website](https://mac.jenny.media/), [privacy policy](https://mac.jenny.media/privacy/)
and [setup instructions](https://mac.jenny.media/support/#high-performance)
explain SSH verification, direct protected traffic and Standard fallback.

## Encryption check

The signed application contains `ITSAppUsesNonExemptEncryption = false`.
The attached build shows “No” for non-exempt encryption. The app was available
in 174 storefronts with France excluded. There was no missing compliance
prompt when attaching it. No territory or encryption setting was changed.

The app includes SSH and OpenSSL. The High Performance implementation uses
RSA, AES and SHA-based authentication through Apple Security, CommonCrypto
and CryptoKit. See the [connection profile](../../../../spec/capability-protocol/v0/ios-high-performance.md),
[pinned transport](https://github.com/kitknox/rootshell-vnc/tree/d77ebf5fc8a4bc72e9219d0fe1a8df4dd033f1ce)
and [local changes](../../../../Native/Dependencies/HighPerformance/).
The existing [distribution decision](../../../build-cache-workflow.md#encryption-submission-metadata)
is consistent with [Apple’s documentation table](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/)
for standard encryption distributed outside France. Recheck before enabling France
or changing the cryptography.

This checks the App Store declaration only. The publisher should confirm
that its export classification and any reporting cover the full app,
including the Screen Sharing protocol. [BIS guidance](https://www.bis.gov/learn-support/encryption-controls/license-exception-enc-740.17-b-3)
addresses protocols as well as algorithms. [Published components](https://www.bis.gov/learn-support/encryption-controls/encryption-items-not-subject-to-ear)
alone do not establish a whole-app exemption.

## Before submission

- Confirm build 258 on a physical iPhone Duo and iPad with a real Mac.
  Check both desktop modes, folding, rotation, input, switching monitors,
  fallback over a private VPN and display and speaker recovery on disconnect.
- Complete the [release checks](../../../ios-high-performance-status.md#release-measurements-and-rollback)
  and obtain approval before adding the version to review.
- App Store Connect displayed a January 15, 2027 deadline for the Location
  Sharing and Dating questions. Address them earlier if editing age ratings.
