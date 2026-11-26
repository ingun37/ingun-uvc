#!/bin/zsh
set -euo pipefail
project_root="${0:A:h:h:h}"
fixture_dir="${1:-${project_root}/test-data/short-4}"
compiler_sources=(
  "${project_root}/ClipCompiler/ClipCompiler/"{BasketSide,BoxScore,BoxScoreVideo,ClipPlanning,ColorTheme,CourtSpotMap,ShotEffect,ShotEffectRendering,VideoCompilation}.swift
)
swiftc -module-cache-path /private/tmp/clip-compiler-module-cache \
  "${compiler_sources[@]}" \
  "${project_root}/ClipCompiler/Tests/Short4FixtureChecks.swift" \
  -o /private/tmp/clip-compiler-short4-checks
/private/tmp/clip-compiler-short4-checks "${fixture_dir}"
