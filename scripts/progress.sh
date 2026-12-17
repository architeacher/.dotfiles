#!/usr/bin/env bash

# Terminal animation for long scripts: a banner with a logo that is built from falling pieces, a yes
# or no question, and a progress line pinned to the bottom row while a step runs. The step's own
# output is never captured or changed: it scrolls above the line.
# Needs scripts/logger.sh (palette, LOG_ESCAPE). Everything is written to stderr, like the log lines.

# The banner logo is played by the animation framework, with the styles of this module.
# shellcheck source=scripts/animation/animation.sh
. "$(dirname "${BASH_SOURCE[0]}")/animation/animation.sh"

readonly PROGRESS_BAR_WIDTH=28
readonly PROGRESS_TRAIL=4
# Cells the trail bounces off the end of the done part, see progress_rebound.
readonly PROGRESS_REBOUND=3
readonly PROGRESS_INTERVAL=0.08
# Below this width the line would wrap on the reserved row.
readonly PROGRESS_MIN_COLUMNS=60
# The line takes the bottom row, the step needs a row above it.
readonly PROGRESS_MIN_ROWS=2
readonly PROGRESS_INDENT="  "
# In place of the indent in front of the selected choice of a question.
readonly PROGRESS_POINTER="❯ "
# Cells the selected choice text is pushed right on selection before bouncing back.
readonly PROGRESS_POINTER_PUSH=2
# Milliseconds per frame of the choice push-and-bounce animation (0 disables intermediate frames).
PROGRESS_POINTER_MS=30
readonly PROGRESS_FULL="█"
readonly PROGRESS_EMPTY="░"
ANIMATION_INDENT="${PROGRESS_INDENT}"

# Arrays are assigned first, then made readonly, see scripts/logger.sh.
PROGRESS_SPINNER=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
readonly PROGRESS_SPINNER

# In front of a question while it waits for its answer, a shape each frame: the star grows to its
# full shape and back in 2 s, slower at both ends, as on the working line of Claude Code.
PROGRESS_STAR=("·" "·" "·" "✢" "✳" "✶" "✶" "✻" "✽" "✽" "✽" "✽" "✽" "✻" "✶" "✶" "✳" "✢" "·" "·")
readonly PROGRESS_STAR
# Seconds between two frames of a question: the clock of the working line of Claude Code while it
# answers. As there, the star grows and shrinks in 2 s, and the glow takes 200 ms a letter.
readonly PROGRESS_ASK_INTERVAL=0.1
# Letters on each side of its head the glow of a question can light, see progress_glow.
readonly PROGRESS_GLOW_REACH=3
# Frames the head of the glow stays on a letter.
readonly PROGRESS_GLOW_PACE=2
# Runs of the glow over a question, from its last letter to its first, before the whole of it glows.
readonly PROGRESS_GLOW_RUNS=2
# Times the whole question glows after the runs, see PROGRESS_PULSE.
readonly PROGRESS_GLOW_PULSES=3
# Frames the question rests after it glows, before the glow runs again.
readonly PROGRESS_GLOW_REST=4
# The full light of the glow: the color of a question this share of the way to the text color, in
# percent. As on the working line of Claude Code, it is a paler shade of the color, not white.
readonly PROGRESS_GLOW_SHINE=40
# A glow of the whole question, its light each frame in percent: to the full light and back in 2 s,
# as the working line of Claude Code flashes while a tool runs (a raised cosine, in eighths).
PROGRESS_PULSE=(0 0 12 25 37 50 62 75 87 100 100 100 87 75 62 50 37 25 12 0)
readonly PROGRESS_PULSE
# Rows of a question: the question, a blank one, the two choices, and the one of the cursor.
readonly PROGRESS_ASK_ROWS=5
# Columns of the widest line besides its text: the mark, push headroom, key, default note, and one to spare.
readonly PROGRESS_ASK_MARGIN=20

# Palette roles of the trail, from its head to its tail. Also the colors of the pieces of the banner
# logo, one after the other in the order they fall.
PROGRESS_THEME_TRAIL=(yellow pink blue cyan)
readonly PROGRESS_THEME_TRAIL
readonly PROGRESS_THEME_SPINNER="cyan"
readonly PROGRESS_THEME_EMPTY="muted"
# What the logo flickers to once it is in place, and the part of the bar that is done. In bold: a
# question.
readonly PROGRESS_THEME_TEXT="text"
# The headline of the banner, in bold: no role of the palette, but the terminal's own bright yellow,
# SGR 93, the color of the tagline under specify's banner (Rich's bright_yellow).
readonly PROGRESS_ANSI_HEADLINE=93
# Colors of the rows that the palettes of the logger do not have, read by log_style as roles of its
# default palette: Claude Code's lavender, the color of its pointer and selection, and white.
# The entries are read through indirect expansion in log_style.
# shellcheck disable=SC2034
{
    RGB_default_periwinkle="177;185;249"
    RGB_default_white="255;255;255"
}
# The rows of the banner logo once it is in place, from the top, a role for each row that is not
# blank, as specify colors its banner a color for each line: white, the orange of the logo, the pink,
# blue and cyan of its pieces, Claude Code's lavender, and white for the shadow under it.
PROGRESS_THEME_ROWS=(white yellow pink blue cyan periwinkle white)
readonly PROGRESS_THEME_ROWS
# A question: the pointer and the key of a choice, and the label of the selected choice.
readonly PROGRESS_THEME_KEY="cyan"
readonly PROGRESS_THEME_SELECTED="green"
# A question while it waits for its answer, and the star in front of it: the orange of the first
# piece of the logo, not in bold, as on the working line of Claude Code. The glow that runs over it
# lights a letter towards a paler shade of it, see PROGRESS_GLOW_SHINE.
readonly PROGRESS_THEME_ASK="yellow"

# Seconds the line of a finished step stays on screen.
PROGRESS_HOLD=0.6
# The largest size the banner plays its logo at, on a terminal with room for it: 1 for its own size,
# 2 for twice its size with specify's shadow at the end, see progress_banner_scale.
PROGRESS_BANNER_SCALE=2
# Set to 0 to skip the logo animation and print the settled banner immediately.
: "${PROGRESS_ANIMATE:=1}"
# Set to 0 to disable pinning the logo above the scrolling install log (VT100 DECSTBM).
PROGRESS_PIN=1
# Minimum rows kept for the scrolling log below a pinned logo header.
readonly PROGRESS_PIN_MIN_LOG_ROWS=8
# Optional sound files played during progress_banner and progress_confirm (empty disables sound).
: "${PROGRESS_SOUND_BANNER:=}"
: "${PROGRESS_SOUND_SELECT:=}"
: "${PROGRESS_SOUND_YES:=}"
: "${PROGRESS_SOUND_NO:=}"

# Styles of the active palette, compiled by progress_set_styles. All are empty when colors are off.
PROGRESS_SGR_TRAIL=()
PROGRESS_SGR_ROWS=()
PROGRESS_SGR_SPINNER=""
PROGRESS_SGR_EMPTY=""
PROGRESS_SGR_TEXT=""
PROGRESS_SGR_TITLE=""
PROGRESS_SGR_HEADLINE=""
PROGRESS_SGR_KEY=""
PROGRESS_SGR_SELECTED=""
# A letter of a question for each distance from the head of the glow, from PROGRESS_GLOW_REACH
# letters behind it to as many ahead of it, then a letter out of its reach.
PROGRESS_SGR_GLOW=()
# The whole question for each frame of a glow of it, see PROGRESS_PULSE.
PROGRESS_SGR_PULSE=()

# The loop that animates a question, see progress_ask_start.
_progress_ask_pid=""
_progress_pid=""
_progress_row=""
_progress_label=""
# The trail as the line before left it, see progress_loop. So it goes on over the steps, and a new
# step does not restart its bounce.
_progress_trail=0
# Steps announced by progress_steps, and how many of them are done.
_progress_total=0
_progress_done=0
# Settled banner eye geometry for idle eye cycling during progress_confirm.
_progress_banner_rows=0
_progress_banner_eye_up=0
_progress_banner_eye_col=0
# Active VT100 DECSTBM pinned header state (see progress_pin_start / progress_pin_stop).
_progress_top=1
_progress_pin_log=""
_progress_pin_prev_tee=""
_progress_pin_header=""
_progress_pin_eye_row=0
_progress_pin_eye_col=0
# Active background sound entries ("<pid>:<marker>") started by progress_play_sound.
_progress_sound_entries=()

# usage: progress_glow <distance>  (REPLY: how much of the light that letter gets, in percent)
# The shape of the glow that runs over a question. The distance is counted in letters from the head
# of the glow: 0 is the head, 1 the letter it reaches next, -1 the one it just left, up to
# PROGRESS_GLOW_REACH each way. With 0 a letter keeps the color of the question, with 100 it gets the
# full light, see PROGRESS_GLOW_SHINE.
progress_glow() {
    local distance="${1}"

    # As on the working line of Claude Code: the head and a letter on each side, all at full light.
    REPLY=0
    (( ${distance#-} > 1 )) || REPLY=100
}

# usage: progress_mix <style> <light> <percent>  (REPLY: the style, its color nearer to the light's)
# The color goes that share of the way to the one of the light: with 0 it stays, with 100 it is the
# light's. Both are styles of log_style, so both in truecolor (38;2;R;G;B) or both in 256 colors
# (38;5;N), where the color cube (16-231) and grayscale ramp (232-255) are mixed and standard
# palette colors (0-15) keep their index. The attribute of the style stays. Without colors both are
# empty, and so is the result.
progress_mix() {
    local style="${1}" \
          light="${2}" \
          percent="${3}"

    REPLY=""
    [[ -n "${style}" ]] || return 0

    case "${style}" in
        *"38;2;"*)
            _progress_mix_rgb "${style%%38;2;*}" "${style##*38;2;}" "${light##*38;2;}" "${percent}" || REPLY="${style}"
            ;;
        *"38;5;"*)
            _progress_mix_256 "${style%%38;5;*}" "${style##*38;5;}" "${light##*38;5;}" "${percent}" || REPLY="${style}"
            ;;
        *)
            REPLY="${style}"
            ;;
    esac
}

# usage: _progress_mix_rgb <prefix> <R;G;B[;...]m> <R;G;B[;...]m> <percent>
_progress_mix_rgb() {
    local prefix="${1}" \
          percent="${4}" \
          channels=() \
          tail \
          red \
          green \
          blue \
          index

    for tail in "${2%m}" "${3%m}"; do
        [[ "${tail}" == *";"*";"* ]] || return 1
        red="${tail%%;*}"
        tail="${tail#*;}"
        green="${tail%%;*}"
        tail="${tail#*;}"
        blue="${tail%%;*}"
        [[ "${red}" =~ ^[0-9]+$ && "${green}" =~ ^[0-9]+$ && "${blue}" =~ ^[0-9]+$ ]] || return 1
        channels+=("${red}" "${green}" "${blue}")
    done

    for (( index = 0; index < 3; index++ )); do
        channels[index]=$(( channels[index] + (channels[index + 3] - channels[index]) * percent / 100 ))
    done

    REPLY="${prefix}38;2;${channels[0]};${channels[1]};${channels[2]}m"
}

# usage: _progress_mix_256 <prefix> <N[;...]m> <N[;...]m> <percent>
_progress_mix_256() {
    local prefix="${1}" \
          first="${2%m}" \
          second="${3%m}" \
          percent="${4}" \
          channels=() \
          color \
          cube \
          step \
          index

    first="${first%%;*}"
    second="${second%%;*}"
    [[ "${first}" =~ ^[0-9]+$ && "${second}" =~ ^[0-9]+$ ]] || return 1

    # Standard palette colors (0-15) and out-of-range indices keep their index.
    if (( first < 16 || first > 255 || second < 16 || second > 255 )); then
        REPLY="${prefix}38;5;${first}m"
        return 0
    fi

    # Two grayscale ramp colors (232-255) mix directly along the 24-step ramp.
    if (( first >= 232 && second >= 232 )); then
        REPLY="${prefix}38;5;$(( first + (second - first) * percent / 100 ))m"
        return 0
    fi

    # Mix in the 6x6x6 cube; a grayscale index maps onto its 0..5 diagonal.
    for color in "${first}" "${second}"; do
        if (( color >= 232 )); then
            step=$(( (color - 232) * 5 / 23 ))
            channels+=("${step}" "${step}" "${step}")
            continue
        fi

        cube=$(( color - 16 ))
        channels+=("$(( cube / 36 ))" "$(( cube / 6 % 6 ))" "$(( cube % 6 ))")
    done

    for (( index = 0; index < 3; index++ )); do
        channels[index]=$(( channels[index] + (channels[index + 3] - channels[index]) * percent / 100 ))
    done

    REPLY="${prefix}38;5;$(( 16 + 36 * channels[0] + 6 * channels[1] + channels[2] ))m"
}

progress_set_styles() {
    local waiting \
          shine \
          index

    for (( index = 0; index < ${#PROGRESS_THEME_TRAIL[@]}; index++ )); do
        log_style "${PROGRESS_THEME_TRAIL[index]}"
        PROGRESS_SGR_TRAIL[index]="${REPLY}"
    done
    for (( index = 0; index < ${#PROGRESS_THEME_ROWS[@]}; index++ )); do
        log_style "${PROGRESS_THEME_ROWS[index]}"
        PROGRESS_SGR_ROWS[index]="${REPLY}"
    done

    log_style "${PROGRESS_THEME_SPINNER}"
    PROGRESS_SGR_SPINNER="${REPLY}"
    log_style "${PROGRESS_THEME_EMPTY}"
    PROGRESS_SGR_EMPTY="${REPLY}"
    log_style "${PROGRESS_THEME_TEXT}"
    PROGRESS_SGR_TEXT="${REPLY}"
    log_style "${PROGRESS_THEME_TEXT}" "${LOG_ATTRIBUTE_BOLD}"
    PROGRESS_SGR_TITLE="${REPLY}"
    PROGRESS_SGR_HEADLINE=""
    [[ -z "${LOG_SGR_RESET}" ]] || PROGRESS_SGR_HEADLINE="${LOG_ESCAPE}[${LOG_ATTRIBUTE_BOLD};${PROGRESS_ANSI_HEADLINE}m"
    log_style "${PROGRESS_THEME_KEY}"
    PROGRESS_SGR_KEY="${REPLY}"
    log_style "${PROGRESS_THEME_SELECTED}"
    PROGRESS_SGR_SELECTED="${REPLY}"

    # A question that waits: its letters in their own color. The glow lights a letter towards its
    # full light as far as progress_glow says, a glow of the whole question as PROGRESS_PULSE says.
    log_style "${PROGRESS_THEME_ASK}"
    waiting="${REPLY}"
    progress_mix "${waiting}" "${PROGRESS_SGR_TEXT}" "${PROGRESS_GLOW_SHINE}"
    shine="${REPLY}"
    PROGRESS_SGR_GLOW=()
    for (( index = -PROGRESS_GLOW_REACH; index <= PROGRESS_GLOW_REACH; index++ )); do
        progress_glow "${index}"
        progress_mix "${waiting}" "${shine}" "${REPLY}"
        PROGRESS_SGR_GLOW[index + PROGRESS_GLOW_REACH]="${REPLY}"
    done
    PROGRESS_SGR_GLOW[2 * PROGRESS_GLOW_REACH + 1]="${waiting}"
    PROGRESS_SGR_PULSE=()
    for (( index = 0; index < ${#PROGRESS_PULSE[@]}; index++ )); do
        progress_mix "${waiting}" "${shine}" "${PROGRESS_PULSE[index]}"
        PROGRESS_SGR_PULSE[index]="${REPLY}"
    done

    # The banner logo: its pieces in the colors of the trail, its rows once it is in place in theirs,
    # what belongs to no piece in the color of the spinner, and the text color it flickers to.
    ANIMATION_COLORS=("${PROGRESS_SGR_TRAIL[@]}")
    ANIMATION_ROW_STYLES=("${PROGRESS_SGR_ROWS[@]}")
    ANIMATION_STYLE_STATIC="${PROGRESS_SGR_SPINNER}"
    ANIMATION_STYLE_TEXT="${PROGRESS_SGR_TEXT}"
    ANIMATION_RESET="${LOG_SGR_RESET}"
    animation_set_fades
}

# True when animation is drawn: stderr is a terminal that understands cursor movement. Off under
# xtrace, where the trace of the drawing loop would flood the screen.
progress_enabled() {
    [[ "${TERM:-dumb}" != "dumb" && "$-" != *x* ]] && log_stderr_is_terminal
}

# Prints "<rows> <columns>" of the terminal on stderr.
progress_terminal_size() {
    stty size <&2 2> /dev/null
}

# usage: progress_room <rows> <columns>  (rows of the terminal in REPLY)
# True when animation is drawn and the terminal is at least that large.
progress_room() {
    local rows="" \
          columns=""

    progress_enabled || return 1

    IFS=' ' read -r rows columns <<< "$(progress_terminal_size)" || return 1
    [[ "${rows}" =~ ^[0-9]+$ && "${columns}" =~ ^[0-9]+$ ]] || return 1
    REPLY="${rows}"

    (( rows >= ${1} && columns >= ${2} ))
}

# usage: progress_steps <count>
# Announces how many steps progress_run will run: the line then shows the share that is done.
progress_steps() {
    _progress_total="${1:?count required}"
    _progress_done=0
}

# usage: progress_steps_of <function>
# Announces one step for each progress_run call in the definition of that function, so that the
# number is not kept by hand. A call in a loop or under a condition counts once.
progress_steps_of() {
    local name="${1:?function required}" \
          call='^[[:space:]]*progress_run[[:space:]]' \
          count=0 \
          line

    while IFS= read -r line; do
        [[ ! "${line}" =~ ${call} ]] || count=$(( count + 1 ))
    done < <(declare -f "${name}")

    progress_steps "${count}"
}

# usage: progress_percent  (REPLY: the share of the announced steps that are done, empty without steps)
progress_percent() {
    REPLY=""
    (( _progress_total > 0 )) || return 0

    REPLY=$(( (_progress_done * 100 + _progress_total / 2) / _progress_total ))
    (( REPLY <= 100 )) || REPLY=100
}

# usage: progress_sweep [percentage]  (REPLY: the cells the trail bounces in)
# The filled part of the bar, so that the trail bounces off where the progress is. The whole bar
# when no percentage is shown.
progress_sweep() {
    REPLY=$(( ${1:-100} * PROGRESS_BAR_WIDTH / 100 ))
}

# usage: progress_rebound <wall>  (REPLY: how far the trail bounces back off the wall, in cells)
# PROGRESS_REBOUND, or the cells its head has left of the wall when there are fewer, at least one.
progress_rebound() {
    REPLY="${PROGRESS_REBOUND}"
    (( REPLY <= ${1} )) || REPLY="${1}"
    (( REPLY > 0 )) || REPLY=1
}

# usage: progress_path <wall> <trail> [kick]  (REPLY: how far its head is from the wall, a frame each)
# The head of the trail is held on the wall, the last cell that is done, as by a magnet: it bounces
# a few cells off it, slower and slower, and falls back, faster and faster, see progress_rebound and
# animation_fall, until the progress changes. These are the frames until it is back on the wall,
# from where the line before left the trail, see progress_loop:
#   not there yet, kicked (the wall moved away), or further away than its bounce
#                      it snaps onto the wall: no frame here
#   on its way left    it rises the rest of its bounce, then falls
#   on its way down    it falls the rest of the way
#   at the wall        it bounces: no frame here
# Without a cell between the wall and the left edge there is no room for it, and no frame.
progress_path() {
    local wall="${1}" \
          trail="${2}" \
          kick="${3:-0}" \
          heights=() \
          rest="" \
          distance \
          fall \
          index \
          top

    REPLY=""
    (( wall >= 1 && trail > 0 && kick == 0 )) || return 0

    progress_rebound "${wall}"
    top="${REPLY}"
    REPLY=""
    distance=$(( wall - (trail - 1) % PROGRESS_BAR_WIDTH ))
    (( distance > 0 && distance <= top )) || return 0

    # The fall it is in, from the top of its bounce.
    animation_fall "${top}"
    fall="${REPLY}"
    read -r -a heights <<< "${fall}"

    if (( (trail - 1) / PROGRESS_BAR_WIDTH == 1 )); then
        # On its way left: the fall played backwards from where it is, then that fall.
        for (( index = ${#heights[@]} - 1; index >= 0; index-- )); do
            (( heights[index] <= distance )) || rest+="${heights[index]} "
        done
        rest+="${fall}"
        REPLY="${rest% }"

        return 0
    fi

    for (( index = 0; index < ${#heights[@]}; index++ )); do
        (( heights[index] >= distance )) || rest+="${heights[index]} "
    done

    REPLY="${rest% }"
}

# usage: progress_frame <step> <label> [percentage] [head]  (line in REPLY)
# The spinner of the step, the bar, the number and the label. With a percentage the bar is filled up
# to it and the number follows the bar: that shows how far the script is. A trail of PROGRESS_TRAIL
# cells ends at the head, in the colors of the trail from the head back, cut at the left edge: it
# bounces in the filled part, in the whole bar without a percentage, and shows that the script is
# alive, see progress_path. Without a head there is no trail.
progress_frame() {
    local step="${1}" \
          label="${2}" \
          percent="${3:-}" \
          head="${4:--1}" \
          bar="" \
          number="" \
          filled=0 \
          sweep \
          age \
          index

    progress_sweep "${percent}"
    sweep="${REPLY}"
    [[ -z "${percent}" ]] || filled="${sweep}"

    for (( index = 0; index < PROGRESS_BAR_WIDTH; index++ )); do
        age=$(( head - index ))

        (( index < sweep && age >= 0 && age < PROGRESS_TRAIL )) && {
            bar+="${PROGRESS_SGR_TRAIL[age * ${#PROGRESS_THEME_TRAIL[@]} / PROGRESS_TRAIL]}${PROGRESS_FULL}"

            continue
        }

        (( index < filled )) && {
            bar+="${PROGRESS_SGR_TEXT}${PROGRESS_FULL}"

            continue
        }

        bar+="${PROGRESS_SGR_EMPTY}${PROGRESS_EMPTY}"
    done

    [[ -z "${percent}" ]] || printf -v number ' %3d%%' "${percent}"

    REPLY="${PROGRESS_INDENT}${PROGRESS_SGR_SPINNER}${PROGRESS_SPINNER[step % ${#PROGRESS_SPINNER[@]}]}"
    REPLY+=" ${bar}${LOG_SGR_RESET}${number} ${label}"
}

# usage: progress_loop <label> <row> [percentage] [trail] [kick]
# Redraws the line on the reserved row until it is ended or the script is gone: the trail goes its
# path from where the line before left it, see progress_path, then bounces off the wall, again and
# again. The trail is 0 before it shows up, else the cell of its head plus 1, plus the width of the
# bar while it rises off the wall. Kick 1: the part that is done just grew, the trail snaps onto its
# new end. Ended, the loop leaves with the trail as its status: a subshell has no other way to hand a
# number back, and the trail is below 128, the status of a loop that was killed before it could
# report.
# usage: _progress_draw_bar <row> <bar> <frame>
# Draws one progress bar frame on <row>. When a pinned logo header with eyes is active and the eye
# expression changes on this tick, updates both the bar and the 2 eye cells in one atomic write.
_progress_draw_bar() {
    local row="${1}" \
          bar="${2}" \
          frame="${3}" \
          eyes=""

    if (( _progress_pin_eye_row > 0 )); then
        animation_eye_glyph "${frame}"
        eyes="${REPLY}"
    fi

    if [[ -z "${eyes}" || "${eyes}" == "${last_eyes:-}" ]]; then
        printf '%s7%s[%d;1H%s%s[K%s8' \
            "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${row}" "${bar}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
        return 0
    fi

    last_eyes="${eyes}"
    animation_eye_paint "${eyes}"
    printf '%s[?2026h%s7%s[%d;1H%s%s[K%s[%d;%dH%s%s8%s[?2026l' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${row}" "${bar}" "${LOG_ESCAPE}" \
        "${LOG_ESCAPE}" "${_progress_pin_eye_row}" "${_progress_pin_eye_col}" "${REPLY}" \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
}

# usage: _progress_loop_distance <frame>  (REPLY: distance from the wall for this frame)
# Step of progress_loop, sharing its distances and bounces arrays.
_progress_loop_distance() {
    local frame="${1}"

    if (( frame < ${#distances[@]} )); then
        REPLY="${distances[frame]}"
        return 0
    fi

    REPLY="${bounces[(frame - ${#distances[@]}) % ${#bounces[@]}]}"
}

progress_loop() {
    local label="${1}" \
          row="${2}" \
          percent="${3:-}" \
          trail="${4:-0}" \
          kick="${5:-0}" \
          distances=() \
          bounces=() \
          frame=0 \
          head="" \
          last_eyes="" \
          distance \
          last \
          wall

    progress_sweep "${percent}"
    wall=$(( REPLY - 1 ))
    # How far from the wall it was: which way it goes in the first frame.
    last="${wall}"
    (( trail == 0 )) || last=$(( wall - (trail - 1) % PROGRESS_BAR_WIDTH ))
    progress_path "${wall}" "${trail}" "${kick}"
    read -r -a distances <<< "${REPLY}"
    progress_rebound "${wall}"
    animation_bounce "${REPLY}"
    read -r -a bounces <<< "${REPLY}"
    (( wall >= 1 )) || trail=0

    # The subshell inherits errexit and, under errtrace, the ERR trap: a failed draw must not log.
    set +eE
    trap - ERR
    trap 'exit "${trail}"' TERM

    while kill -0 "$$" 2> /dev/null; do
        (( wall < 1 )) || {
            _progress_loop_distance "${frame}"
            distance="${REPLY}"
            head=$(( wall - distance ))
            # On its way left when it got further from the wall.
            trail=$(( head + 1 ))
            (( distance <= last )) || trail=$(( trail + PROGRESS_BAR_WIDTH ))
            last="${distance}"
        }

        progress_frame "${frame}" "${label}" "${percent}" "${head}"
        _progress_draw_bar "${row}" "${REPLY}" "${frame}"

        frame=$(( frame + 1 ))
        sleep "${PROGRESS_INTERVAL}"
    done
}

# usage: progress_start <label>
# Reserves the bottom row with a scroll region (preserving any pinned top header) and animates the
# line there in the background.
# shortcut: the size is read once per step, a resize leaves the line on the old row until the next step.
progress_start() {
    local label="${1:?label required}" \
          min_rows="${PROGRESS_MIN_ROWS}" \
          rows

    progress_stop
    (( _progress_top <= 1 )) || min_rows=$(( _progress_top + 1 ))
    progress_room "${min_rows}" "${PROGRESS_MIN_COLUMNS}" || return 0
    rows="${REPLY}"

    # The newline scrolls once if the cursor is on the bottom row, so the row is free. The region
    # change moves the cursor home, hence save and restore around it.
    printf '\n%s7%s[%d;%dr%s8%s[1A' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${_progress_top}" "$(( rows - 1 ))" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2

    _progress_row="${rows}"
    _progress_label="${label}"
    progress_animate
}

# Ends the loop that draws the line, if there is one, and keeps its trail, see _progress_trail. What
# the loop drew stays on the row.
progress_halt() {
    local trail=0

    [[ -n "${_progress_pid}" ]] || return 0

    kill "${_progress_pid}" 2> /dev/null || true
    wait "${_progress_pid}" 2> /dev/null || trail="$?"
    _progress_pid=""

    # 128 and more: the loop was killed before it could report, the trail stays as it was.
    (( trail >= 128 )) || _progress_trail="${trail}"
}

# usage: progress_animate [kick]
# Draws the line of the current step on the reserved row, in the background, with the percentage of
# now and the trail where the line before left it. Takes the place of a loop that is already drawing.
# Kick 1: the part that is done just grew, the trail rushes to its new end.
progress_animate() {
    local kick="${1:-0}"

    progress_halt
    progress_percent

    # Not holding stdout: a caller's command substitution would wait for the loop.
    progress_loop "${_progress_label}" "${_progress_row}" "${REPLY}" "${_progress_trail}" "${kick}" > /dev/null &
    _progress_pid="$!"
}

# Counts a step as done. A line that is drawn shows the new percentage at once, and its trail rushes
# to the new end of the part that is done.
progress_advance() {
    _progress_done=$(( _progress_done + 1 ))

    [[ -n "${_progress_pid}" ]] || return 0
    (( _progress_total > 0 )) || return 0

    progress_animate 1
}

# Stops the line, clears its row and restores the scroll region (keeping any pinned top header).
# Does nothing without a start.
progress_stop() {
    [[ -n "${_progress_pid}" ]] || return 0

    progress_halt
    if (( _progress_top > 1 )); then
        printf '%s7%s[%d;%dr%s[%d;1H%s[K%s8' \
            "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${_progress_top}" "${_progress_row}" \
            "${LOG_ESCAPE}" "${_progress_row}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
        return 0
    fi

    printf '%s7%s[r%s[%d;1H%s[K%s8' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${_progress_row}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
}

# Keeps the line of a finished step on screen, so that a step that returns at once is still seen.
# Does nothing when no line is drawn: a pipe, a file and a small terminal never wait.
# shortcut: a long step waits as well, wait only for the missing time once Bash 3.2 is dropped (EPOCHREALTIME).
progress_hold() {
    [[ -n "${_progress_pid}" ]] || return 0

    sleep "${PROGRESS_HOLD}"
}

# usage: progress_run <label> <command> [argument...]
# Runs the command with the line below it and returns its status. A command that succeeds counts as
# a step that is done. The command is not run in a condition, so errexit and the ERR trap still apply
# inside it: the script's exit handler has to call progress_stop.
progress_run() {
    local label="${1:?label required}" \
          status

    shift

    progress_start "${label}"
    "$@"
    # Reached on failure only when errexit is off.
    status="$?"
    (( status != 0 )) || progress_advance
    progress_hold
    progress_stop

    return "${status}"
}

# usage: progress_banner_scale <height>
# Sets ANIMATION_SCALE to the largest size of the logo the terminal has room for, up to
# PROGRESS_BANNER_SCALE: the rows of the canvas, the headroom, the logo and the line, and a row for
# the cursor below it, and its columns, where a piece that starts bigger can reach past the logo,
# and at twice the size one more for the shadow. False when there is room for none. A row that
# wraps would break the redraw.
progress_banner_scale() {
    local height="${1}" \
          scale

    for (( scale = PROGRESS_BANNER_SCALE; scale >= 1; scale-- )); do
        animation_canvas_height "${scale}" "${height}"
        progress_room "$(( REPLY + 1 ))" \
            "$(( ANIMATION_REACH * scale + scale - 1 + ${#PROGRESS_INDENT} ))" || continue
        ANIMATION_SCALE="${scale}"

        return 0
    done

    return 1
}

# usage: progress_center <width> [reach]  (REPLY: the blanks in front of a text that wide)
# On a terminal, as many blanks as center the text, as specify centers its banner: half of what the
# line leaves, rounded down. Never so many that the reach, the columns the text can take, runs past
# the end of the line, and none where the text is wider than the line. Anywhere else the indent: a
# pipe or a file has no width to center in.
progress_center() {
    local width="${1}" \
          reach="${2:-${1}}" \
          columns="" \
          blanks

    REPLY="${PROGRESS_INDENT}"
    progress_enabled || return 0
    IFS=' ' read -r _ columns <<< "$(progress_terminal_size)" || return 0
    [[ "${columns}" =~ ^[0-9]+$ ]] || return 0

    blanks=$(( (columns - width) / 2 ))
    (( blanks <= columns - reach )) || blanks=$(( columns - reach ))
    (( blanks >= 0 )) || blanks=0
    printf -v REPLY '%*s' "${blanks}" ""
}

# Records the settled banner eye geometry when animation_play produced eyes at scale 2.
_progress_banner_record_eyes() {
    (( ANIMATION_SETTLED_EYE_UP > 0 )) || return 0

    _progress_banner_rows=$(( ANIMATION_SETTLED_ROWS + ANIMATION_TOP_PADDING ))
    # Five lines sit between the logo and the question: blank, headline, blank, subtitle, blank.
    _progress_banner_eye_up=$(( ANIMATION_SETTLED_EYE_UP + 5 ))
    _progress_banner_eye_col="${ANIMATION_SETTLED_EYE_COL}"
}

# Draws the banner logo: plain text without room/UTF-8, static settled when PROGRESS_ANIMATE=0,
# or animated via animation_play otherwise.
_progress_banner_logo() {
    local height="${1}" \
          indent \
          row

    # The cells are cut by column, which needs a shell that counts characters, not bytes: in a
    # locale without UTF-8 the logo is printed whole.
    if (( height == 0 || ${#PROGRESS_FULL} != 1 )) || ! progress_banner_scale "${height}"; then
        progress_center "${ANIMATION_WIDTH}"
        indent="${REPLY}"
        for (( row = 0; row < height; row++ )); do
            printf '%s%s%s%s\n' "${indent}" "${PROGRESS_SGR_TEXT}" "${ANIMATION_ART[row]}" "${LOG_SGR_RESET}" >&2
        done
        return 0
    fi

    if (( PROGRESS_ANIMATE == 0 )); then
        _animation_shadow
        progress_center "$(( ANIMATION_WIDTH * ANIMATION_SCALE + ANIMATION_SCALE - 1 ))"
        ANIMATION_INDENT="${REPLY}"
        _animation_settled_frame "${ANIMATION_EYES_OPEN}"
        printf '%s' "${REPLY}" >&2
        return 0
    fi

    # The canvas of this banner, centered as one block: the art and, at twice its size, the
    # column of its shadow. Where a piece reaches past the art the canvas still ends on the line.
    progress_center "$(( ANIMATION_WIDTH * ANIMATION_SCALE + ANIMATION_SCALE - 1 ))" \
        "$(( ANIMATION_REACH * ANIMATION_SCALE + ANIMATION_SCALE - 1 ))"
    ANIMATION_INDENT="${REPLY}"
    progress_play_sound "${PROGRESS_SOUND_BANNER}"
    animation_play
    _progress_banner_record_eyes
}

# usage: progress_banner <logo file> <headline> <subtitle> [animation file]
# Shows the logo, then the headline in bold bright yellow between two blank lines, the subtitle and a
# blank line. The logo is animated on a terminal with room for it, built from the pieces of the
# animation file, and printed at once anywhere else (or when PROGRESS_ANIMATE=0): the text is the
# same, the animated logo ends below the headroom and a row lower. It can play at twice its size and
# end with specify's shadow, see progress_banner_scale. On a terminal the logo is centered as one
# block, and the headline and the subtitle each on its own, as specify centers its banner and its
# tagline, see progress_center.
progress_banner() {
    local file="${1:?logo file required}" \
          headline="${2:?headline required}" \
          subtitle="${3:?subtitle required}" \
          animation="${4:-}" \
          ANIMATION_INDENT="${ANIMATION_INDENT}" \
          ANIMATION_DEFER_EYES=1 \
          indent

    _progress_banner_rows=0
    _progress_banner_eye_up=0
    _progress_banner_eye_col=0
    (( PROGRESS_ANIMATE == 1 )) || animation=""
    animation_load "${file}" "${animation}"
    _progress_banner_logo "${#ANIMATION_ART[@]}"

    progress_center "${#headline}"
    indent="${REPLY}"
    progress_center "${#subtitle}"
    printf '\n%s%s%s%s\n\n%s%s%s%s\n\n' \
        "${indent}" "${PROGRESS_SGR_HEADLINE}" "${headline}" "${LOG_SGR_RESET}" \
        "${REPLY}" "${PROGRESS_SGR_EMPTY}" "${subtitle}" "${LOG_SGR_RESET}" >&2
}

# True when a question can be asked: the terminal shows it and the answer is typed there.
progress_interactive() {
    [[ -t 0 ]] && log_stderr_is_terminal
}

# usage: progress_ask_frame <frame> <question>  (line in REPLY)
# The question while it waits for its answer: the star in its shape of the frame, in the color of a
# letter the glow is not on, and the question. A glow runs over it from its last letter to its
# first, a letter every PROGRESS_GLOW_PACE frames, PROGRESS_GLOW_RUNS times: its head starts its reach
# after the last letter and runs until it is as far before the first one. Then the whole question
# glows PROGRESS_GLOW_PULSES times, rests PROGRESS_GLOW_REST frames, and all starts over.
progress_ask_frame() {
    local frame="${1}" \
          question="${2}" \
          out=$(( 2 * PROGRESS_GLOW_REACH + 1 )) \
          pulse="${#PROGRESS_PULSE[@]}" \
          letters="" \
          last="" \
          distance \
          head \
          index \
          run \
          runs \
          style \
          time

    run=$(( (${#question} + 2 * PROGRESS_GLOW_REACH) * PROGRESS_GLOW_PACE ))
    runs=$(( PROGRESS_GLOW_RUNS * run ))
    time=$(( frame % (runs + PROGRESS_GLOW_PULSES * pulse + PROGRESS_GLOW_REST) ))
    REPLY="${PROGRESS_SGR_GLOW[out]}${PROGRESS_STAR[frame % ${#PROGRESS_STAR[@]}]} "

    # After the runs the whole question has one style, while it glows and while it rests.
    if (( time >= runs )); then
        style="${PROGRESS_SGR_GLOW[out]}"
        (( time - runs >= PROGRESS_GLOW_PULSES * pulse )) || style="${PROGRESS_SGR_PULSE[(time - runs) % pulse]}"
        REPLY+="${style}${question}${LOG_SGR_RESET}"
        return 0
    fi

    head=$(( ${#question} - 1 + PROGRESS_GLOW_REACH - time % run / PROGRESS_GLOW_PACE ))

    for (( index = 0; index < ${#question}; index++ )); do
        # Counted the way the glow goes: the letters it reaches next are ahead of its head.
        distance=$(( head - index ))
        style="${PROGRESS_SGR_GLOW[out]}"
        (( distance < -PROGRESS_GLOW_REACH || distance > PROGRESS_GLOW_REACH )) ||
            style="${PROGRESS_SGR_GLOW[distance + PROGRESS_GLOW_REACH]}"

        # A style once for the letters in a row that share it.
        [[ "${style}" == "${last}" ]] || letters+="${style}"
        last="${style}"
        letters+="${question:index:1}"
    done

    REPLY+="${letters}${LOG_SGR_RESET}"
}

# usage: progress_ask_animated <question> <yes label> <no label>
# True when the question is animated: colors are on, since the glow is one, the shell counts
# characters, not bytes, and the terminal has a row for each line of the question and is wider than
# its lines. A line that wraps would move the question off the row that is drawn over.
progress_ask_animated() {
    local text \
          width=0

    [[ -n "${LOG_SGR_RESET}" ]] && (( ${#PROGRESS_FULL} == 1 )) || return 1

    for text in "$@"; do
        (( ${#text} <= width )) || width="${#text}"
    done

    progress_room "${PROGRESS_ASK_ROWS}" "$(( width + PROGRESS_ASK_MARGIN ))"
}

# usage: progress_ask_draw <line> [eye glyphs]
# One write: save the cursor, draw the line on the row of the question, clear the rest, optionally
# update the banner's eye cells above it, and restore the cursor.
progress_ask_draw() {
    local line="${1}" \
          eyes="${2:-}"

    if [[ -n "${eyes}" ]] && (( _progress_banner_eye_up > 0 )); then
        animation_eye_paint "${eyes}"
        printf '%s[?2026h%s7%s[%dA\r%s%s[K%s[%dA%s[%dG%s%s8%s[?2026l' \
            "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "$(( PROGRESS_ASK_ROWS - 1 ))" \
            "${line}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${_progress_banner_eye_up}" \
            "${LOG_ESCAPE}" "${_progress_banner_eye_col}" "${REPLY}" \
            "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
        return 0
    fi

    printf '%s7%s[%dA\r%s%s[K%s8' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "$(( PROGRESS_ASK_ROWS - 1 ))" "${line}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
}

# usage: _progress_ask_eye_for <frame> <mood>  (REPLY: eye glyphs for this tick, or empty)
_progress_ask_eye_for() {
    local frame="${1}" \
          mood="${2}"

    REPLY=""
    [[ "${mood}" != "sad" ]] || { animation_eye_glyph "${frame}" sad; return 0; }
    [[ "${mood}" != "yes" || "${frame}" -ge 2 ]] || { REPLY="${ANIMATION_EYES_OPEN}"; return 0; }
    [[ "${mood}" != "yes" ]] || { animation_eye_glyph "$(( frame - 2 ))"; return 0; }
    (( frame >= ANIMATION_EYE_PROMPT_DELAY )) || return 0

    animation_eye_glyph "$(( frame - ANIMATION_EYE_PROMPT_DELAY ))"
}

# usage: _progress_ask_eyes <frame> <mood>  (REPLY: eye glyphs if changed, else empty)
# Picks the banner eye glyphs for this tick of progress_ask_loop and deduplicates against last_eyes.
_progress_ask_eyes() {
    local next

    REPLY=""
    (( banner_eyes == 1 )) || return 0

    _progress_ask_eye_for "${1}" "${2}"
    next="${REPLY}"
    REPLY=""
    [[ -n "${next}" && "${next}" != "${last_eyes}" ]] || return 0

    last_eyes="${next}"
    REPLY="${next}"
}

# usage: progress_ask_loop <question> [mood]
# Draws the question a frame after the other, until it is ended or the script is gone. When an eyed
# banner sits visibly above the prompt, cycles the logo's eyes too: mood "sad" immediately plays the
# sad cycle, "yes" resets to open eyes and resumes the normal 3-beat cycle, and "normal" (initial)
# waits ANIMATION_EYE_PROMPT_DELAY ticks before starting Beat 1.
progress_ask_loop() {
    local question="${1}" \
          mood="${2:-normal}" \
          frame=0 \
          banner_eyes=0 \
          last_eyes="" \
          line

    # As in progress_loop: a failed draw must not log.
    set +eE
    trap - ERR
    trap 'exit 0' TERM

    if (( _progress_banner_eye_up > 0 )) && progress_room "$(( _progress_banner_rows + 5 + PROGRESS_ASK_ROWS ))" "${_progress_banner_eye_col}"; then
        banner_eyes=1
    fi

    while kill -0 "$$" 2> /dev/null; do
        progress_ask_frame "${frame}" "${question}"
        line="${REPLY}"
        _progress_ask_eyes "${frame}" "${mood}"
        progress_ask_draw "${line}" "${REPLY}"

        frame=$(( frame + 1 ))
        sleep "${PROGRESS_ASK_INTERVAL}"
    done
}

# usage: progress_ask_start <question> <yes label> <no label> [mood]
# Animates the question in the background, where it is animated, see progress_ask_animated.
# shortcut: the star and the glow start over after each key that draws the choices, hand the frame
# back as progress_loop does its trail if that shows.
progress_ask_start() {
    local mood="${4:-normal}"

    progress_ask_animated "${1}" "${2}" "${3}" || return 0

    # Not holding stdout: a caller's command substitution would wait for the loop.
    progress_ask_loop "${1}" "${mood}" > /dev/null &
    _progress_ask_pid="$!"
}

# Ends the loop that animates the question, if there is one. What it drew stays on the row.
progress_ask_halt() {
    [[ -n "${_progress_ask_pid}" ]] || return 0

    kill "${_progress_ask_pid}" 2> /dev/null || true
    wait "${_progress_ask_pid}" 2> /dev/null || true
    _progress_ask_pid=""
}

# usage: progress_ask_stop <question>
# Ends the animation of the question, if there is one, and puts the question (and open eyes ▪▪) back.
progress_ask_stop() {
    [[ -n "${_progress_ask_pid}" ]] || return 0
    progress_ask_halt

    if (( _progress_banner_eye_up == 0 )); then
        progress_ask_draw "${PROGRESS_SGR_TITLE}${1}${LOG_SGR_RESET}"
        return 0
    fi

    progress_ask_draw "${PROGRESS_SGR_TITLE}${1}${LOG_SGR_RESET}" "${ANIMATION_EYES_OPEN}"
    _progress_banner_rows=0
    _progress_banner_eye_up=0
    _progress_banner_eye_col=0
}

# usage: progress_choices <yes label> <no label> <selected> [push]
# A step of progress_confirm: a line for each choice. The selected one, 0 for yes or 1 for no, is
# marked with the pointer and the style of its label. Push (0..PROGRESS_POINTER_PUSH) nudges the
# selected choice's text that many cells to the right while keeping the pointer at column 1.
progress_choices() {
    local yes="${1}" \
          no="${2}" \
          selected="${3}" \
          push="${4:-0}" \
          pad="" \
          marks=("${PROGRESS_INDENT}" "${PROGRESS_INDENT}") \
          styles=("${PROGRESS_SGR_EMPTY}" "${PROGRESS_SGR_EMPTY}")

    printf -v pad '%*s' "${push}" ""
    marks[selected]="${PROGRESS_POINTER}${pad}"
    styles[selected]="${PROGRESS_SGR_SELECTED}"

    printf '%s%s%-4s%s %s%s%s %s(default)%s\n' \
        "${PROGRESS_SGR_KEY}" "${marks[0]}" "y" "${LOG_SGR_RESET}" \
        "${styles[0]}" "${yes}" "${LOG_SGR_RESET}" \
        "${PROGRESS_SGR_EMPTY}" "${LOG_SGR_RESET}" >&2
    printf '%s%s%-4s%s %s%s%s\n' \
        "${PROGRESS_SGR_KEY}" "${marks[1]}" "n" "${LOG_SGR_RESET}" \
        "${styles[1]}" "${no}" "${LOG_SGR_RESET}" >&2
}

# usage: _progress_select_draw <selected> [push]
# A step of progress_select: redraws both choice lines atomically over the two lines before.
_progress_select_draw() {
    printf '%s[?2026h%s[2A%s[J' "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
    progress_choices "${yes}" "${no}" "${1}" "${2:-0}"
    printf '%s[?2026l' "${LOG_ESCAPE}" >&2
}

# Runs play_sound in a detached worker that removes its liveness marker on exit and forwards
# termination signals to play_sound so afplay stops immediately.
_progress_sound_run() {
    local sound="${1}" \
          marker="${2}" \
          child=""

    set +eE
    trap - ERR
    trap '[[ -z "${child}" ]] || kill "${child}" 2> /dev/null || true; rm -f "${marker}"; exit 0' TERM INT HUP

    play_sound "${sound}" &
    child="$!"
    wait "${child}" 2> /dev/null || true
    rm -f "${marker}"
}

# usage: progress_play_sound <sound file>
# Plays a sound file asynchronously, detached so it never blocks key handling, holds pipes open,
# or leaves shell jobs behind. Tracks each playback with a liveness marker so progress_sound_stop
# can stop still-running sounds without risking reused PIDs. Does nothing when the path is empty
# or play_sound is unavailable.
progress_play_sound() {
    local sound="${1:-}" \
          marker \
          pid

    [[ -n "${sound}" ]] && declare -F play_sound > /dev/null 2>&1 || return 0

    marker="$(mktemp "${TMPDIR:-/tmp}/dotfiles-sound.XXXXXX")" || return 0

    _progress_sound_run "${sound}" "${marker}" < /dev/null > /dev/null 2>&1 &
    pid="$!"
    disown "${pid}" 2> /dev/null || true
    _progress_sound_entries+=("${pid}:${marker}")
}

# Stops any background sounds started by progress_play_sound that are still running and clears
# their tracking state. Safe to call repeatedly or when no sound was started.
progress_sound_stop() {
    local entry \
          pid \
          marker

    (( ${#_progress_sound_entries[@]} > 0 )) || return 0

    for entry in "${_progress_sound_entries[@]}"; do
        pid="${entry%%:*}"
        marker="${entry#*:}"

        # Only signal while the worker's liveness marker still exists, so a PID reused by the OS
        # after playback finished is never signaled.
        [[ -e "${marker}" ]] || continue
        kill "${pid}" 2> /dev/null || true
        rm -f "${marker}"
    done

    _progress_sound_entries=()
}

# usage: progress_select <selected> [quiet]
# A step of progress_confirm, which shares its locals: moves the pointer to the new choice (keeping
# its X column), pushes that choice's text right, and bounces it back to its resting column. Nothing
# where nothing can be drawn over, see progress_enabled, or when the choice did not change. Plays
# PROGRESS_SOUND_SELECT unless quiet is 1. The animation of the question pauses meanwhile: two that
# draw at once would move each other's cursor.
progress_select() {
    local target="${1}" \
          quiet="${2:-0}" \
          from="${selected}" \
          mood="yes" \
          push

    progress_enabled || return 0
    (( target != from )) || return 0

    selected="${target}"
    (( selected == 0 )) || mood="sad"
    (( quiet == 1 )) || progress_play_sound "${PROGRESS_SOUND_SELECT}"
    progress_ask_halt

    if (( PROGRESS_POINTER_MS > 0 && PROGRESS_POINTER_PUSH > 0 )); then
        for (( push = 1; push <= PROGRESS_POINTER_PUSH; push++ )); do
            _progress_select_draw "${selected}" "${push}"
            animation_wait "${PROGRESS_POINTER_MS}"
        done
        for (( push = PROGRESS_POINTER_PUSH - 1; push >= 1; push-- )); do
            _progress_select_draw "${selected}" "${push}"
            animation_wait "${PROGRESS_POINTER_MS}"
        done
    fi

    _progress_select_draw "${selected}" 0
    progress_ask_start "${question}" "${yes}" "${no}" "${mood}"
}

# usage: _progress_confirm_sound <answered> <answer>
# Plays the yes or no sound when the user confirmed a choice.
_progress_confirm_sound() {
    local answered="${1}" \
          answer="${2}"

    (( answered == 1 )) || return 0
    if (( answer == 0 )); then
        progress_play_sound "${PROGRESS_SOUND_YES}"
        return 0
    fi

    progress_play_sound "${PROGRESS_SOUND_NO}"
}

# usage: progress_confirm <question> <yes label> <no label>
# Shows both choices, yes selected, and reads keys. The arrows up and down select yes and no, Enter
# takes what is selected. y and Y say yes, n and N say no. Any other key is skipped, and so are the
# arrows where nothing can be drawn over, see progress_select. True for yes. Without a terminal
# nothing is asked and the answer is yes: a pipe or a job cannot type. No when the input ends before
# an answer. While it waits the question is animated, see progress_ask_frame, where it can be, see
# progress_ask_animated: answered, it is the plain question again.
progress_confirm() {
    local question="${1:?question required}" \
          yes="${2:?yes label required}" \
          no="${3:?no label required}" \
          answer=1 \
          answered=0 \
          selected=0 \
          typed="" \
          before \
          key

    progress_interactive || return 0

    printf '%s%s%s\n\n' "${PROGRESS_SGR_TITLE}" "${question}" "${LOG_SGR_RESET}" >&2
    progress_choices "${yes}" "${no}" "${selected}"
    animation_pointer_push
    progress_ask_start "${question}" "${yes}" "${no}"

    while IFS= read -r -s -n 1 key; do
        # An arrow comes as three characters: an escape, [ or O, then A for up or B for down.
        before="${typed}"
        typed=""

        case "${before}:${key}" in
            *:"${LOG_ESCAPE}") typed="escape" ;;
            escape:"[" | escape:O) typed="arrow" ;;
            arrow:A) progress_select 0 ;;
            arrow:B) progress_select 1 ;;
            arrow:*) ;;
            *:)
                answer="${selected}"
                answered=1

                break
                ;;
            *:y | *:Y)
                progress_select 0 1
                answer=0
                answered=1

                break
                ;;
            *:n | *:N)
                progress_select 1 1
                answered=1

                break
                ;;
        esac
    done

    progress_ask_stop "${question}"
    animation_pointer_pop
    _progress_confirm_sound "${answered}" "${answer}"

    # The key is not shown: a blank line sets what follows apart from the choices.
    printf '\n' >&2

    return "${answer}"
}

# usage: _progress_pin_fit  (sets ANIMATION_SCALE, ANIMATION_INDENT, logo_body, REPLY=total rows)
# Picks the largest settled logo scale (up to PROGRESS_BANNER_SCALE) whose header plus
# PROGRESS_PIN_MIN_LOG_ROWS fits in the terminal. Updates caller's logo_body local.
_progress_pin_fit() {
    local scale \
          min_cols

    for (( scale = PROGRESS_BANNER_SCALE; scale >= 1; scale-- )); do
        ANIMATION_SCALE="${scale}"
        _animation_shadow
        progress_center "$(( ANIMATION_WIDTH * scale + scale - 1 ))"
        ANIMATION_INDENT="${REPLY}"
        _animation_settled_frame "${ANIMATION_EYES_OPEN}"
        (( ANIMATION_SETTLED_ROWS > 0 )) || continue

        logo_body="${REPLY}"
        min_cols=$(( ANIMATION_WIDTH * scale + scale - 1 ))
        (( min_cols >= PROGRESS_MIN_COLUMNS )) || min_cols="${PROGRESS_MIN_COLUMNS}"
        progress_room "$(( ANIMATION_SETTLED_ROWS + 6 + PROGRESS_PIN_MIN_LOG_ROWS ))" "${min_cols}" || continue
        return 0
    done

    return 1
}

# usage: _progress_pin_build_header <logo body> <headline> <subtitle>  (REPLY: full header string)
# Formats the settled logo, headline, and subtitle with 1 leading and 1 trailing blank line.
_progress_pin_build_header() {
    local logo_body="${1}" \
          headline="${2}" \
          subtitle="${3}" \
          headline_indent \
          subtitle_indent

    progress_center "${#headline}"
    headline_indent="${REPLY}"
    progress_center "${#subtitle}"
    subtitle_indent="${REPLY}"

    printf -v REPLY '\n%s\n%s%s%s%s\n\n%s%s%s%s\n\n' \
        "${logo_body}" \
        "${headline_indent}" "${PROGRESS_SGR_HEADLINE}" "${headline}" "${LOG_SGR_RESET}" \
        "${subtitle_indent}" "${PROGRESS_SGR_EMPTY}" "${subtitle}" "${LOG_SGR_RESET}"
}

# usage: progress_pin_start <logo file> <headline> <subtitle> [animation file]
# Pins the settled logo, headline, and subtitle above a VT100 DECSTBM scroll region so install logs
# stream below the logo while the bottom progress bar and live eyes animate in lockstep. Logs are
# captured to a temporary file in TMPDIR and replayed into native scrollback on progress_pin_stop.
# Silently falls back to normal scrolling on Warp, small terminals, pipes, or when PROGRESS_PIN=0.
progress_pin_start() {
    local file="${1:?logo file required}" \
          headline="${2:?headline required}" \
          subtitle="${3:?subtitle required}" \
          animation="${4:-}" \
          ANIMATION_INDENT="${ANIMATION_INDENT}" \
          logo_body="" \
          total_rows \
          header_rows \
          log_file

    progress_pin_stop
    (( PROGRESS_PIN == 1 )) && progress_enabled || return 0
    [[ "${TERM_PROGRAM:-}" != "WarpTerminal" ]] || return 0
    (( ${#PROGRESS_FULL} == 1 )) || return 0

    (( PROGRESS_ANIMATE == 1 )) || animation=""
    animation_load "${file}" "${animation}"
    (( ${#ANIMATION_ART[@]} > 0 )) || return 0
    _progress_pin_fit || return 0
    total_rows="${REPLY}"

    log_file="$(mktemp "${TMPDIR:-/tmp}/dotfiles-install.XXXXXX")" || return 0
    _progress_pin_build_header "${logo_body}" "${headline}" "${subtitle}"
    header_rows=$(( ANIMATION_SETTLED_ROWS + 6 ))

    _progress_pin_log="${log_file}"
    _progress_pin_prev_tee="${LOG_TEE_FILE:-}"
    LOG_TEE_FILE="${log_file}"
    _progress_pin_header="${REPLY}"
    _progress_top=$(( header_rows + 1 ))
    _progress_pin_eye_row=0
    _progress_pin_eye_col=0
    (( ANIMATION_SETTLED_EYE_UP == 0 )) || {
        _progress_pin_eye_row=$(( 2 + ANIMATION_SETTLED_ROWS - ANIMATION_SETTLED_EYE_UP ))
        _progress_pin_eye_col="${ANIMATION_SETTLED_EYE_COL}"
    }

    printf '%s[?2026h%s[r%s[2J%s[H%s%s[%d;%dr%s[%d;1H%s[?2026l' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" \
        "${_progress_pin_header}" \
        "${LOG_ESCAPE}" "${_progress_top}" "${total_rows}" \
        "${LOG_ESCAPE}" "${_progress_top}" \
        "${LOG_ESCAPE}" >&2
}

# Releases the VT100 scroll region, replays captured install logs under the clean banner into native
# terminal scrollback, and deletes the temporary log file. Safe to call repeatedly.
progress_pin_stop() {
    local header="${_progress_pin_header}" \
          log_file="${_progress_pin_log}" \
          prev_tee="${_progress_pin_prev_tee}" \
          was_pinned=0

    (( _progress_top <= 1 )) || was_pinned=1
    _progress_top=1
    _progress_pin_log=""
    _progress_pin_prev_tee=""
    _progress_pin_header=""
    _progress_pin_eye_row=0
    _progress_pin_eye_col=0

    if (( was_pinned == 0 )); then
        [[ -z "${log_file}" ]] || rm -f "${log_file}"
        return 0
    fi

    LOG_TEE_FILE="${prev_tee}"
    progress_halt
    printf '%s[r%s[2J%s[H%s' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${header}" >&2
    [[ ! -s "${log_file}" ]] || cat "${log_file}" >&2 || true
    [[ -z "${log_file}" ]] || rm -f "${log_file}"
}

progress_set_styles
