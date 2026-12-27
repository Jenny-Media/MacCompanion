#!/bin/bash
set -euo pipefail
"$(brew --prefix python@3.14)/libexec/bin/python3" \
  "${CI_PRIMARY_REPOSITORY_PATH:?}/scripts/prepare_cloud_ios_packages.py" \
  --derived-data "${CI_DERIVED_DATA_PATH:?}" --verify-only
if [[ "${CI_XCODEBUILD_ACTION:-}" == archive && "${CI_XCODEBUILD_EXIT_CODE:-0}" == 0 ]]; then
  "$(brew --prefix python@3.14)/libexec/bin/python3" \
    "${CI_PRIMARY_REPOSITORY_PATH:?}/scripts/openssl_symbols.py" \
    --archive "${CI_ARCHIVE_PATH:?}" --openssl "${CI_WORKSPACE_PATH:?}/maccompanion-native/openssl"
  "$(brew --prefix python@3.14)/libexec/bin/python3" \
    "${CI_PRIMARY_REPOSITORY_PATH:?}/scripts/prepare_cloud_transport.py" --archive "$CI_ARCHIVE_PATH"
fi
