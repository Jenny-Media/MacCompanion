# Pinned iOS transport inputs

The iOS candidate and the offline verifier share this source. The comment
about offline compilation in the original adapter describes its first use.
Preserve the original bytes for the indexed input check. The adapter is
compiled only inside the pinned Swift package, never as an app source.

The [packager](../../../scripts/high_performance_qa_package.py) verifies
the adapter and applies the iOS patch to the selected upstream files.
The [release policy](../../../spec/dependency-policy/v0/ios-app-store.json)
pins the resulting package and license independently of the offline inputs.
The Standard app omits this package.
