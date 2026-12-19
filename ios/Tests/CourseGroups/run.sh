#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/Models.swift" "$tmp/check"; rmdir "$tmp"' EXIT
src=../../StudyPal
{
    echo 'import Foundation'
    echo 'struct SimulationQuestion: Codable, Hashable {}'
    echo 'struct ReviewRecord: Codable {}'
    sed -n '/^struct Question:/,/^}/p; /^struct Interview:/,/^}/p; /^struct Chapter:/,/^}/p; /^struct StudyProgress:/,/^}/p' "$src/StudyData.swift"
    sed -n '/^enum StudyMode:/,/^}/p; /^struct StudyPack:/,/^}/p' "$src/StudyPack.swift"
} > "$tmp/Models.swift"
swiftc "$src/AgentCourse.swift" "$src/CourseGroups.swift" "$src/SQLiteDatabase.swift" "$tmp/Models.swift" main.swift -o "$tmp/check"
"$tmp/check"
