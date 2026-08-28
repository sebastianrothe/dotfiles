#!/bin/sh
# ABOUTME: statusline-command.sh — Claude Code status line script
# ABOUTME: Shows model, context usage, token counts, current directory, and git branch

input=$(cat)

# --- Formatting helpers ---
# Abbreviates a token count with a K/M suffix, dot as decimal point (e.g. 45800 -> 45.8K)
format_tokens() {
  LC_NUMERIC=C awk -v n="$1" 'BEGIN {
    if (n >= 1000000) printf "%.1fM", n / 1000000;
    else if (n >= 1000) printf "%.1fK", n / 1000;
    else printf "%d", n;
  }'
}

# Renders a 12-cell block-character bar for a 0-100 percentage, tiered green/yellow/red
progress_bar() {
  LC_NUMERIC=C awk -v pct="$1" 'BEGIN {
    width = 12
    filled = int(pct * width / 100)
    if (filled > width) filled = width
    if (filled < 0) filled = 0
    color = (pct < 50) ? "\033[32m" : (pct < 80) ? "\033[33m" : "\033[31m"
    bar = color
    for (i = 0; i < filled; i++) bar = bar "█"
    bar = bar "\033[2m"
    for (i = filled; i < width; i++) bar = bar "⣿"
    bar = bar "\033[0m"
    printf "%s", bar
  }'
}

# Formats milliseconds as h/m/s (e.g. 5425000 -> 1h 30m, 65000 -> 1m 5s, 45000 -> 45s)
format_duration() {
  LC_NUMERIC=C awk -v ms="$1" 'BEGIN {
    total = int(ms / 1000)
    h = int(total / 3600)
    m = int((total % 3600) / 60)
    s = total % 60
    if (h > 0) printf "%dh %dm", h, m
    else if (m > 0) printf "%dm %ds", m, s
    else printf "%ds", s
  }'
}

# --- Model ---
model=$(echo "$input" | jq -r '.model.display_name // .model.id // "unknown"')

# --- Context window ---
# Prefer remaining_percentage (compaction-aware: accounts for compaction reserves,
# so 100% used means compaction is about to fire) over the raw used_percentage.
remaining_pct=$(echo "$input" | jq -r '.context_window.remaining_percentage // empty')
if [ -n "$remaining_pct" ]; then
  used_pct=$(LC_NUMERIC=C awk -v r="$remaining_pct" 'BEGIN { printf "%.4f", 100 - r }')
else
  used_pct=$(echo "$input" | jq -r '.context_window.used_percentage // empty')
fi
total_tokens=$(echo "$input" | jq -r '.context_window.context_window_size // empty')
input_tokens=$(echo "$input" | jq -r '.context_window.total_input_tokens // empty')

# --- Session cost ---
cost_usd=$(echo "$input" | jq -r '.cost.total_cost_usd // empty')

# --- Session duration & cache hit rate ---
duration_ms=$(echo "$input" | jq -r '.cost.total_duration_ms // empty')
cache_pct=$(echo "$input" | jq -r '
  (.context_window.current_usage // {}) as $u |
  (($u.input_tokens // 0) + ($u.cache_read_input_tokens // 0)) as $total |
  if $total > 0 then (($u.cache_read_input_tokens // 0) * 100 / $total | floor) else empty end
')

# --- Current directory (up to 3 components) ---
cwd=$(echo "$input" | jq -r '.workspace.current_dir // .cwd // ""')
home="$HOME"
short_path="${cwd/#$home/~}"
short_path=$(echo "$short_path" | awk -F'/' '{
  n=NF; start=n-2;
  if(start<1) start=1;
  out="";
  for(i=start;i<=n;i++){
    if(out!="") out=out"/";
    out=out$i
  }
  if(substr($0,1,1)=="~" && start>1) out=".../" out;
  print out
}')

# --- Git branch (skip optional lock) ---
branch=""
if [ -n "$cwd" ] && [ -d "$cwd/.git" ] || git -C "$cwd" rev-parse --git-dir >/dev/null 2>&1; then
  branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null || git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
fi

# --- Assemble output ---
# Colors: cyan=model, yellow=context, white=tokens, blue=cost, green=dir, magenta=branch
printf "\033[36m%s\033[0m" "$model"

if [ -n "$used_pct" ] && [ -n "$total_tokens" ] && [ -n "$input_tokens" ]; then
  used_pct_rounded=$(printf "%.0f" "$used_pct")
  printf "  %s \033[33m%s%% used\033[0m  \033[37m%s / %s tokens\033[0m" \
    "$(progress_bar "$used_pct_rounded")" "$used_pct_rounded" "$(format_tokens "$input_tokens")" "$(format_tokens "$total_tokens")"
elif [ -n "$used_pct" ]; then
  used_pct_rounded=$(printf "%.0f" "$used_pct")
  printf "  %s \033[33m%s%% used\033[0m" "$(progress_bar "$used_pct_rounded")" "$used_pct_rounded"
fi

if [ -n "$cost_usd" ]; then
  printf "  \033[34m\$%s\033[0m" "$(LC_NUMERIC=C awk -v n="$cost_usd" 'BEGIN { printf "%.2f", n }')"
fi

if [ -n "$duration_ms" ] && [ "$duration_ms" -gt 0 ] 2>/dev/null; then
  printf "  \033[36m⏱ %s\033[0m" "$(format_duration "$duration_ms")"
fi

if [ -n "$cache_pct" ] && [ "$cache_pct" -gt 0 ] 2>/dev/null; then
  printf "  \033[2m↻%s%%\033[0m" "$cache_pct"
fi

printf "  \033[32m%s\033[0m" "$short_path"

if [ -n "$branch" ]; then
  printf "  \033[35m(%s)\033[0m" "$branch"
fi
