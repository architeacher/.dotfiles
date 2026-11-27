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
readonly PROGRESS_FULL="█"
readonly PROGRESS_EMPTY="░"
ANIMATION_INDENT="${PROGRESS_INDENT}"

# Arrays are assigned first, then made readonly, see scripts/logger.sh.
PROGRESS_SPINNER=("⠋" "⠙" "⠹" "⠸" "⠼" "⠴" "⠦" "⠧" "⠇" "⠏")
readonly PROGRESS_SPINNER

# Palette roles of the trail, from its head to its tail. Also the colors of the pieces of the banner
# logo, one after the other in the order they fall.
PROGRESS_THEME_TRAIL=(yellow pink blue cyan)
readonly PROGRESS_THEME_TRAIL
readonly PROGRESS_THEME_SPINNER="cyan"
readonly PROGRESS_THEME_EMPTY="muted"
# The logo once it is in place, and the part of the bar that is done. In bold: the headline of the
# banner and a question.
readonly PROGRESS_THEME_TEXT="text"
# A question: the pointer and the key of a choice, and the label of the selected choice.
readonly PROGRESS_THEME_KEY="cyan"
readonly PROGRESS_THEME_SELECTED="green"

# Seconds the line of a finished step stays on screen.
PROGRESS_HOLD=0.6

# Styles of the active palette, compiled by progress_set_styles. All are empty when colors are off.
PROGRESS_SGR_TRAIL=()
PROGRESS_SGR_SPINNER=""
PROGRESS_SGR_EMPTY=""
PROGRESS_SGR_TEXT=""
PROGRESS_SGR_TITLE=""
PROGRESS_SGR_KEY=""
PROGRESS_SGR_SELECTED=""

_progress_pid=""
_progress_row=""
_progress_label=""
# The trail as the line before left it, see progress_loop. So it goes on over the steps, and a new
# step does not restart its bounce.
_progress_trail=0
# Steps announced by progress_steps, and how many of them are done.
_progress_total=0
_progress_done=0

progress_set_styles() {
    local index

    for (( index = 0; index < ${#PROGRESS_THEME_TRAIL[@]}; index++ )); do
        log_style "${PROGRESS_THEME_TRAIL[index]}"
        PROGRESS_SGR_TRAIL[index]="${REPLY}"
    done

    log_style "${PROGRESS_THEME_SPINNER}"
    PROGRESS_SGR_SPINNER="${REPLY}"
    log_style "${PROGRESS_THEME_EMPTY}"
    PROGRESS_SGR_EMPTY="${REPLY}"
    log_style "${PROGRESS_THEME_TEXT}"
    PROGRESS_SGR_TEXT="${REPLY}"
    log_style "${PROGRESS_THEME_TEXT}" "${LOG_ATTRIBUTE_BOLD}"
    PROGRESS_SGR_TITLE="${REPLY}"
    log_style "${PROGRESS_THEME_KEY}"
    PROGRESS_SGR_KEY="${REPLY}"
    log_style "${PROGRESS_THEME_SELECTED}"
    PROGRESS_SGR_SELECTED="${REPLY}"

    # The banner logo: its pieces in the colors of the trail, what belongs to no piece in the color
    # of the spinner, and the text color it flickers to.
    ANIMATION_COLORS=("${PROGRESS_SGR_TRAIL[@]}")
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
    else
        for (( index = 0; index < ${#heights[@]}; index++ )); do
            (( heights[index] >= distance )) || rest+="${heights[index]} "
        done
    fi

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
            if (( frame < ${#distances[@]} )); then
                distance="${distances[frame]}"
            else
                distance="${bounces[(frame - ${#distances[@]}) % ${#bounces[@]}]}"
            fi

            head=$(( wall - distance ))
            # On its way left when it got further from the wall.
            trail=$(( head + 1 ))
            (( distance <= last )) || trail=$(( trail + PROGRESS_BAR_WIDTH ))
            last="${distance}"
        }

        progress_frame "${frame}" "${label}" "${percent}" "${head}"
        # One write per frame: save the cursor, draw on the row, clear the rest, restore the cursor.
        printf '%s7%s[%d;1H%s%s[K%s8' \
            "${LOG_ESCAPE}" "${LOG_ESCAPE}" "${row}" "${REPLY}" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2

        frame=$(( frame + 1 ))
        sleep "${PROGRESS_INTERVAL}"
    done
}

# usage: progress_start <label>
# Reserves the bottom row with a scroll region and animates the line there in the background.
# shortcut: the size is read once per step, a resize leaves the line on the old row until the next step.
progress_start() {
    local label="${1:?label required}" \
          rows

    progress_stop
    progress_room "${PROGRESS_MIN_ROWS}" "${PROGRESS_MIN_COLUMNS}" || return 0
    rows="${REPLY}"

    # The newline scrolls once if the cursor is on the bottom row, so the row is free. The region
    # change moves the cursor home, hence save and restore around it.
    printf '\n%s7%s[1;%dr%s8%s[1A' \
        "${LOG_ESCAPE}" "${LOG_ESCAPE}" "$(( rows - 1 ))" "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2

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

# Stops the line, clears its row and gives the whole screen back. Does nothing without a start.
progress_stop() {
    [[ -n "${_progress_pid}" ]] || return 0

    progress_halt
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

# usage: progress_banner <logo file> <headline> <subtitle> [animation file]
# Shows the logo, then a blank line, the headline in bold, the subtitle and a blank line. The logo
# is animated on a terminal with room for it, built from the pieces of the animation file, and
# printed at once anywhere else: the text is the same, the animated logo ends below the headroom
# and a row lower.
progress_banner() {
    local file="${1:?logo file required}" \
          headline="${2:?headline required}" \
          subtitle="${3:?subtitle required}" \
          animation="${4:-}" \
          height \
          row

    animation_load "${file}" "${animation}"
    height="${#ANIMATION_ART[@]}"

    # The rows of the canvas, the headroom, the logo and the line, and a row for the cursor below
    # it, and its columns, where a piece that starts bigger can reach past the logo. A row that
    # wraps would break the redraw. The cells are cut by column, which needs a shell that counts
    # characters, not bytes: in a locale without UTF-8 the logo is printed whole.
    if (( height > 0 && ${#PROGRESS_FULL} == 1 )) &&
        progress_room "$(( ANIMATION_HEADROOM + height + 2 ))" "$(( ANIMATION_REACH + ${#PROGRESS_INDENT} ))"; then
        animation_play
    else
        for (( row = 0; row < height; row++ )); do
            printf '%s%s%s%s\n' "${PROGRESS_INDENT}" "${PROGRESS_SGR_TEXT}" "${ANIMATION_ART[row]}" "${LOG_SGR_RESET}" >&2
        done
    fi

    printf '\n%s%s%s%s\n%s%s%s%s\n\n' \
        "${PROGRESS_INDENT}" "${PROGRESS_SGR_TITLE}" "${headline}" "${LOG_SGR_RESET}" \
        "${PROGRESS_INDENT}" "${PROGRESS_SGR_EMPTY}" "${subtitle}" "${LOG_SGR_RESET}" >&2
}

# True when a question can be asked: the terminal shows it and the answer is typed there.
progress_interactive() {
    [[ -t 0 ]] && log_stderr_is_terminal
}

# usage: progress_choices <yes label> <no label> <selected>
# A step of progress_confirm: a line for each choice. The selected one, 0 for yes or 1 for no, is
# marked with the pointer and the style of its label.
progress_choices() {
    local yes="${1}" \
          no="${2}" \
          selected="${3}" \
          marks=("${PROGRESS_INDENT}" "${PROGRESS_INDENT}") \
          styles=("${PROGRESS_SGR_EMPTY}" "${PROGRESS_SGR_EMPTY}")

    marks[selected]="${PROGRESS_POINTER}"
    styles[selected]="${PROGRESS_SGR_SELECTED}"

    printf '%s%s%-4s%s %s%s%s %s(default)%s\n' \
        "${PROGRESS_SGR_KEY}" "${marks[0]}" "y" "${LOG_SGR_RESET}" \
        "${styles[0]}" "${yes}" "${LOG_SGR_RESET}" \
        "${PROGRESS_SGR_EMPTY}" "${LOG_SGR_RESET}" >&2
    printf '%s%s%-4s%s %s%s%s\n' \
        "${PROGRESS_SGR_KEY}" "${marks[1]}" "n" "${LOG_SGR_RESET}" \
        "${styles[1]}" "${no}" "${LOG_SGR_RESET}" >&2
}

# usage: progress_select <selected>
# A step of progress_confirm, which shares its locals: selects a choice and draws both over the ones
# before. Nothing where nothing can be drawn over, see progress_enabled.
progress_select() {
    progress_enabled || return 0

    selected="${1}"
    printf '%s[2A%s[J' "${LOG_ESCAPE}" "${LOG_ESCAPE}" >&2
    progress_choices "${yes}" "${no}" "${selected}"
}

# usage: progress_confirm <question> <yes label> <no label>
# Shows both choices, yes selected, and reads keys. The arrows up and down select yes and no, Enter
# takes what is selected. y and Y say yes, n and N say no. Any other key is skipped, and so are the
# arrows where nothing can be drawn over, see progress_select. True for yes. Without a terminal
# nothing is asked and the answer is yes: a pipe or a job cannot type. No when the input ends before
# an answer.
progress_confirm() {
    local question="${1:?question required}" \
          yes="${2:?yes label required}" \
          no="${3:?no label required}" \
          answer=1 \
          selected=0 \
          typed="" \
          before \
          key

    progress_interactive || return 0

    printf '%s%s%s\n\n' "${PROGRESS_SGR_TITLE}" "${question}" "${LOG_SGR_RESET}" >&2
    progress_choices "${yes}" "${no}" "${selected}"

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

                break
                ;;
            *:y | *:Y)
                progress_select 0
                answer=0

                break
                ;;
            *:n | *:N)
                progress_select 1

                break
                ;;
        esac
    done

    # The key is not shown: a blank line sets what follows apart from the choices.
    printf '\n' >&2

    return "${answer}"
}

progress_set_styles
