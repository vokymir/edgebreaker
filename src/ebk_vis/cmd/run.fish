#!/usr/bin/env fish
# Run from this directory; Odin bundles the raylib/raygui libraries.
odin run . --debug -define:TRACE=true $argv
