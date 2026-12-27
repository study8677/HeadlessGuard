#!/usr/bin/env bash
# Shared by build-app.sh and install.sh. Stage on the destination filesystem.
prepare_bundle() {
    local parent=$1
    if [[ $parent != /* || $parent == / || -L $parent ]]; then
        echo "Expected an absolute, non-symlink destination directory" >&2
        return 1
    fi
    mkdir -p "$parent"
    destination="$parent/Headless Guard.app"
    if [[ -L $destination ]] || { [[ -e $destination ]] &&
        [[ $(plutil -extract CFBundleIdentifier raw -o - "$destination/Contents/Info.plist") != io.github.study8677.HeadlessGuard ]]; }; then
        echo "Refusing to replace an unrecognized app or symlink" >&2
        return 1
    fi
    work=$(mktemp -d "$parent/.headless-guard.XXXXXXXX")
    staged="$work/Headless Guard.app"
    trap cleanup_bundle EXIT
}

cleanup_bundle() {
    if [[ -e $work/previous ]]; then
        if [[ -e $destination || -L $destination ]] || ! mv "$work/previous" "$destination"; then
            printf 'Previous app preserved in %s\n' "$work/previous" >&2
            return 1
        fi
    fi
    rm -rf "$work"
}

publish_bundle() {
    codesign --verify --strict "$staged"
    if [[ -e $destination ]]; then
        mv "$destination" "$work/previous"
    fi
    mv "$staged" "$destination"
    rm -rf "$work/previous"
}
