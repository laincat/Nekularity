#!/bin/sh
# Local simulator build only. Keep the compiler cache private to this user.
set -eu

fail() { printf 'xcode-cas-build: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 0 ] || fail 'Usage: [NK_SCHEME=NekularityU] [NK_CONFIGURATION=Release] scripts/xcode-cas-build.sh'
scheme=${NK_SCHEME:-Nekularity}
configuration=${NK_CONFIGURATION:-Debug}
case "$scheme" in Nekularity|NekularityU) ;; *) fail 'NK_SCHEME must be Nekularity or NekularityU' ;; esac
case "$configuration" in Debug|Release) ;; *) fail 'NK_CONFIGURATION must be Debug or Release' ;; esac
[ "$(uname -s)" = Darwin ] || fail 'Requires macOS and Xcode 27 or later'
version=$(xcodebuild -version) || fail 'Select a full Xcode 27+ installation with DEVELOPER_DIR'
major=$(printf '%s\n' "$version" | awk '/^Xcode / {print int($2)}')
[ "${major:-0}" -ge 27 ] || fail 'Requires Xcode 27 or later'

CDPATH='' cd -P "$(dirname "$0")/.."
root=$(pwd -P)
# SwiftPM derives -package-name from the directory, before prefix mapping.
if [ "${root##*/}" != Nekularity ]; then
    printf 'Warning: %s can change -package-name. Use e.g. A/Nekularity and B/Nekularity for cross-worktree hits.\n' "$root" >&2
fi
project=Nekularity.xcodeproj
[ -d Vendor/VeneraCatCore.xcframework ] || fail 'Run scripts/fetch-core.sh first'
[ -f "$project/project.pbxproj" ] || fail 'Run xcodegen generate first'
[ -f "$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" ] ||
    fail 'Resolve packages first with xcodebuild -resolvePackageDependencies -project Nekularity.xcodeproj -scheme Nekularity'

base="$HOME/Library/Caches/Nekularity"
key=$(printf '%s' "$root" | shasum -a 256 | cut -c1-20)
cas=${NK_CAS_PATH:-$base/CAS}
derived=${NK_DERIVED_DATA:-$base/DerivedData/$key}
for path in "$cas" "$derived"; do
    case "$path" in /*) ;; *) fail 'NK_CAS_PATH and NK_DERIVED_DATA must be absolute paths' ;; esac
done
umask 077
mkdir -p "$cas" "$derived"
[ ! "$cas" -ef "$derived" ] || fail 'Use separate CAS and DerivedData directories'
printf 'CAS: %s\nDerivedData: %s\n' "$cas" "$derived"
export EnableCacheMetricsLogs=YES
exec xcodebuild -project "$project" -scheme "$scheme" -configuration "$configuration" \
    -destination 'generic/platform=iOS Simulator' -sdk iphonesimulator \
    -derivedDataPath "$derived" -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
    -showBuildTimingSummary "ARCHS=$(uname -m)" ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO INDEX_ENABLE_DATA_STORE=NO \
    COMPILATION_CACHE_ENABLE_CACHING=YES "COMPILATION_CACHE_CAS_PATH=$cas" \
    SWIFT_ENABLE_PREFIX_MAPPING=YES SWIFT_ENABLE_PROJECT_PREFIX_MAPPING=YES \
    CLANG_ENABLE_PREFIX_MAPPING=YES CLANG_ENABLE_PROJECT_PREFIX_MAPPING=YES \
    "SWIFT_OTHER_PREFIX_MAPPINGS=\"$root=/^wt\"" "CLANG_OTHER_PREFIX_MAPPINGS=\"$root=/^wt\"" \
    build-for-testing
