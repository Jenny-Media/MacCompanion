# Direct High Performance Screen Sharing for Internal TestFlight

On iPhone and iPad, an explicit action on a saved Mac or in Quick Connect opens a separate
connection using the Mac’s built-in Screen Sharing service. An eligible
Apple-silicon Mac must be reachable on the local network or a private route
that carries Apple’s UDP media. This path opens no SSH connection. Existing
Desktop, Trackpad & Keyboard, Terminal, Files, and paired capability grants keep
their own admission and transport.

## Admission and teardown

- Use the app lock and existing Mac access rules. The viewer selects one configured
  address and enters a Screen Sharing account name and password for the attempt.
  Quick Connect can save the Mac after verified video, using the existing
  user-selected Save to My Macs option.
  Never read or write the SSH or saved Desktop credentials for this mode. Resolve
  the selected address before dialing, accept only addresses permitted by the
  existing private endpoint policy, and use that exact numeric destination for
  TCP and UDP. No authentication retry against alternate addresses.
- Require Apple RFB 3.889 and Apple Screen Sharing SRP (type 36). Verify the SRP
  server proof using the engine’s vetted groups and golden vectors. The proof
  authenticates the Screen Sharing account, so a different host sharing the
  same account secret is indistinguishable. The beta asks the tester to select
  the intended Mac and does not create a durable host pin.
- Permit the normal negotiation prelude. Require a verified encrypted
  ComCryption server record and a decoded frame from UDP packets accepted by
  the negotiated SRTP context before making the desktop visible or enabling
  pointer or keyboard input. SRTP keys are sent only in encrypted control.
  Drop raw UDP and TCP-carried video for this mode. The initial desktop carries
  one display. A login success or media offer alone does not enable controls.
- Treat unsupported authentication, unprotected control, loss of connection,
  and a startup deadline without a protected frame as distinct failures where
  the underlying engine can identify them. No automatic security, quality, or
  SSH fallback. A new attempt requires an explicit user action and fresh input.
- Cancel pending work, close transport and hide the desktop on Stop, owner
  removal, app lock, or when the scene leaves the foreground. Resume requires
  an explicit new connection. No clipboard bridge, file-transfer UI, retention,
  or content diagnostics in the beta.

See the [indexed admission cases](../../fixtures/direct-high-performance-beta-v1.json).
