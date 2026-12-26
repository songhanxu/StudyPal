#!/bin/sh
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/Message.swift" "$tmp/check" "$tmp/chat.sqlite" "$tmp/chat.sqlite-shm" "$tmp/chat.sqlite-wal"; rmdir "$tmp"' EXIT
src=../../StudyPal
{ echo 'import Foundation'; sed -n '/^struct CoachChatMessage:/,/^}/p' "$src/AIService.swift"; sed -n '/^struct StudyDocument:/,/^}/p' "$src/StudyPack.swift"; } > "$tmp/Message.swift"
swiftc "$src/AppLanguage.swift" "$src/SQLiteDatabase.swift" "$src/AgentCore.swift" "$src/CoachConversation.swift" "$src/CoachMarkdown.swift" "$tmp/Message.swift" ChatTests.swift -o "$tmp/check"
"$tmp/check" "$tmp/chat.sqlite"
