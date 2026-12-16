#!/bin/bash
# Mirrors the new recorder's file contract: a partial beside the output,
# renamed on SIGTERM, deleted on SIGUSR2. Lifecycle lines as in handshake mode.
out="$3"
partial="$(dirname "$out")/.$(basename "${out%.*}").partial-$$.mp4"
if [[ -p /dev/stdin ]]; then stdin=pipe; else stdin=other; fi
sidecar="${out%.*}.events.jsonl"
trap 'mv "$partial" "$out"; [[ "${RECORDER_EVENTS:-}" == 1 ]] && echo "events of take $$" > "$sidecar"; exit 0' TERM
trap 'rm -f "$partial"; exit 2' USR2
trap 'echo windowclip:capturing; echo "take $$ max=${RECORDER_MAX_SIDE:-none} events=${RECORDER_EVENTS:-none} stdin=$stdin codec=${RECORDER_CODEC:-none} keyframe=${RECORDER_KEYFRAME_S:-none}" > "$partial"' USR1
# STANDIN_ENV_DIR: write the environment this recorder was given, sorted, to <dir>/env-<pid>.
if [[ -n "${STANDIN_ENV_DIR:-}" ]]; then env -0 | LC_ALL=C sort -z > "$STANDIN_ENV_DIR/env-$$"; fi
# STANDIN_MIC: mic and level lines to print during warm-up, separated by "|".
if [[ -n "${STANDIN_MIC:-}" ]]; then
  IFS='|' read -ra mic_lines <<< "$STANDIN_MIC"
  for line in "${mic_lines[@]}"; do echo "windowclip:$line"; done
fi
sleep "${STANDIN_ARM_DELAY:-0}"
echo windowclip:armed
while true; do sleep 0.05; done
