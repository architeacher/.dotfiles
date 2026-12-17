#!/usr/bin/env bats
# Run: bats tests/progress.bats

setup() {
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/common.sh"
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/progress.sh"

    CAPTURE="${BATS_TEST_TMPDIR}/stderr"
    LOGO="${BATS_TEST_DIRNAME}/../assets/logo/logo.txt"
    # A logo of two rows and its animation: three pieces without moves. They fall in the order of
    # their names: A is the B, B is the column of the As, C is the column of the Cs. The line under
    # the logo is there under A and B from the start, C brings the rest of it.
    SMALL_LOGO="${BATS_TEST_TMPDIR}/small.txt"
    SMALL_ANIMATION="${BATS_TEST_TMPDIR}/small-animation.txt"
    printf 'A  C\nAB C\n' > "${SMALL_LOGO}"
    printf 'B  C\nBA C\n==CC\n' > "${SMALL_ANIMATION}"
    # The banner logo does not wait between its frames.
    animation_wait() { :; }
    PROGRESS_HOLD=0
    # A fall of two or three rows then takes a frame per row, as the frames below are counted.
    ANIMATION_GRAVITY=750
}

# Makes the module believe stderr is a 24x80 terminal.
fake_terminal() {
    TERM="xterm"
    log_stderr_is_terminal() { return 0; }
    progress_terminal_size() { printf '24 80\n'; }
}

# usage: count_cells <text> <cell>  (count in REPLY, independent of the locale's character width)
count_cells() {
    local rest="${1//${2}/}"

    REPLY=$(( (${#1} - ${#rest}) / ${#2} ))
}

# --- progress_frame ---------------------------------------------------------

@test "progress_frame: the trail ends at the head, cut at the left edge" {
    # <head>|<the bar, # for a full cell, . for an empty one>
    # Without a percentage the bar is empty but for the trail, wherever it is.
    local cases=(
        "|............................"
        "0|#..........................."
        "3|####........................"
        "10|.......####................."
        "27|........................####"
    ) \
    entry head expected bar

    for entry in "${cases[@]}"; do
        IFS='|' read -r head expected <<< "${entry}"

        progress_frame 0 "Homebrew" "" "${head}"
        bar="${REPLY#*"${PROGRESS_SPINNER[0]} "}"
        bar="${bar%% *}"
        bar="${bar//"${PROGRESS_FULL}"/#}"
        bar="${bar//"${PROGRESS_EMPTY}"/.}"

        [ "${bar}" == "${expected}" ] || { echo "head '${head}': ${bar}"; return 1; }
    done
}

@test "progress_rebound: three cells, fewer when the head has fewer left of the wall, at least one" {
    # <wall>|<cells it bounces back>
    local cases=(
        "1|1"
        "2|2"
        "3|3"
        "13|3"
        "27|3"
        "0|1"
    ) \
    entry wall expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r wall expected <<< "${entry}"

        progress_rebound "${wall}"

        [ "${REPLY}" -eq "${expected}" ] || { echo "wall ${wall}: ${REPLY}"; return 1; }
    done
}

@test "progress_path: the head snaps onto the wall, or goes on with its bounce from where the line before left it" {
    # <wall>|<trail: its head + 1, + the width of the bar while it rises>|<kick>|<cells from the wall>
    # The wall is in the fourteenth cell: off it the head bounces back three cells. A head on its way
    # down falls the rest of its fall, one on its way up rises the rest of its bounce first. Before it
    # shows up, kicked, or further away than its bounce, it snaps onto the wall: no frame.
    local cases=(
        "13|0|0|"
        "13|0|1|"
        "17|8|1|"
        "13|11|0|2"
        "13|12|0|"
        "13|14|0|"
        "13|41|0|2 3 3 2"
        "13|40|0|3 3 2"
        "13|38|0|"
        "13|5|0|"
        "2|1|0|1"
        "0|0|0|"
        "-1|5|1|"
    ) \
    entry wall trail kick expected

    ANIMATION_GRAVITY=500

    for entry in "${cases[@]}"; do
        IFS='|' read -r wall trail kick expected <<< "${entry}"

        progress_path "${wall}" "${trail}" "${kick}"

        [ "${REPLY}" == "${expected}" ] || { echo "wall ${wall}, trail ${trail}, kick ${kick}: '${REPLY}'"; return 1; }
    done
}

@test "progress_frame: the bar keeps its width" {
    local head full

    for head in "" 0 10 27; do
        progress_frame 0 "Homebrew" "" "${head}"
        count_cells "${REPLY}" "${PROGRESS_FULL}"
        full="${REPLY}"

        progress_frame 0 "Homebrew" "" "${head}"
        count_cells "${REPLY}" "${PROGRESS_EMPTY}"

        [ "$(( full + REPLY ))" -eq "${PROGRESS_BAR_WIDTH}" ] || { echo "'${head}': ${full} + ${REPLY}"; return 1; }
    done
}

@test "progress_frame: shows the spinner frame of the step and the label" {
    progress_frame 3 "Homebrew packages"
    [[ "${REPLY}" == *"${PROGRESS_SPINNER[3]}"*"Homebrew packages" ]]

    progress_frame "${#PROGRESS_SPINNER[@]}" "Homebrew packages"
    [[ "${REPLY}" == *"${PROGRESS_SPINNER[0]}"* ]]
}

@test "progress_frame: the bar fills up to the percentage, the trail adds no cell to it, the number follows" {
    # <head>|<percentage>|<full cells>|<what follows the bar>
    # The trail is in the filled part: its cells are full anyway.
    local cases=(
        "||0| Homebrew"
        "|0|0|   0% Homebrew"
        "3|17|4|  17% Homebrew"
        "0|50|14|  50% Homebrew"
        "13|50|14|  50% Homebrew"
        "27|100|28| 100% Homebrew"
    ) \
    entry head percent expected rest

    for entry in "${cases[@]}"; do
        IFS='|' read -r head percent expected rest <<< "${entry}"

        progress_frame 0 "Homebrew" "${percent}" "${head}"
        [[ "${REPLY}" == *"${rest}" ]] || { echo "${percent}%: ${REPLY}"; return 1; }
        [[ "${REPLY}" != *"%"* || -n "${percent}" ]] || { echo "a percentage without steps: ${REPLY}"; return 1; }

        count_cells "${REPLY}" "${PROGRESS_FULL}"
        [ "${REPLY}" -eq "${expected}" ] || { echo "${percent}% with '${head}': ${REPLY} full cells, want ${expected}"; return 1; }
    done
}

@test "progress_frame: the trail in the colors of the trail, a cell each, from the head back, over the filled part" {
    run env LOG_COLOR="always" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        progress_frame 0 Homebrew 50 13
        printf '%s\n' \"\${REPLY}\"
        printf '%s\n' \"\${PROGRESS_SGR_TEXT}\${PROGRESS_FULL}\"
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[0]}\${PROGRESS_FULL}\"
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[1]}\${PROGRESS_FULL}\"
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[2]}\${PROGRESS_FULL}\"
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[3]}\${PROGRESS_FULL}\"
        printf '%s\n' \"\${PROGRESS_SGR_EMPTY}\${PROGRESS_EMPTY}\"
    "
    [ "${status}" -eq 0 ]

    # 14 cells are filled. The head is on the last one, at the wall, and the trail goes back to the
    # eleventh: ten cells are left in the text color, the trail is in its colors from the tail to the
    # head, a cell each. The empty part starts right after the head.
    count_cells "${lines[0]}" "${lines[1]}"
    [ "${REPLY}" -eq 10 ]
    [[ "${lines[0]}" == *"${lines[5]}${lines[4]}${lines[3]}${lines[2]}${lines[6]}"* ]]
}

@test "progress_percent: the share of the announced steps that are done, none without steps" {
    # <steps announced>|<steps done>|<percentage>
    local cases=(
        "0|3|"
        "6|0|0"
        "6|1|17"
        "6|2|33"
        "6|3|50"
        "6|4|67"
        "6|5|83"
        "6|6|100"
        "6|7|100"
    ) \
    entry total completed expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r total completed expected <<< "${entry}"
        _progress_total="${total}"
        _progress_done="${completed}"

        progress_percent
        [ "${REPLY}" == "${expected}" ] || { echo "${completed} of ${total}: '${REPLY}', want '${expected}'"; return 1; }
    done
}

@test "progress_frame: no escape sequence when colors are off" {
    progress_frame 4 "Homebrew"
    [[ "${REPLY}" != *"${LOG_ESCAPE}"* ]]
}

@test "progress_frame: colored with the palette when colors are on" {
    run env LOG_COLOR="always" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        progress_frame 4 Homebrew
        printf '%s' \"\${REPLY}\"
    "
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"${LOG_ESCAPE}[38;"* ]]
}

# --- progress_enabled -------------------------------------------------------

@test "progress_enabled: only on a terminal that is not dumb" {
    run progress_enabled
    [ "${status}" -ne 0 ]

    fake_terminal
    progress_enabled

    TERM="dumb"
    run progress_enabled
    [ "${status}" -ne 0 ]
}

# --- progress_room ----------------------------------------------------------

@test "progress_room: true when the terminal is at least that large, its rows in REPLY" {
    local cases=(
        "24|80|0"
        "2|60|0"
        "25|80|1"
        "24|81|1"
    ) \
    entry rows columns expected

    fake_terminal

    for entry in "${cases[@]}"; do
        IFS='|' read -r rows columns expected <<< "${entry}"

        run progress_room "${rows}" "${columns}"
        [ "${status}" -eq "${expected}" ] || { echo "${rows}x${columns}: status ${status}, want ${expected}"; return 1; }
    done

    progress_room 2 60
    [ "${REPLY}" -eq 24 ]
}

@test "progress_room: false without a terminal and for a size that is not a number" {
    run progress_room 1 1
    [ "${status}" -ne 0 ]

    fake_terminal
    progress_terminal_size() { printf 'unknown\n'; }

    run progress_room 1 1
    [ "${status}" -ne 0 ]
}

@test "progress_start: nothing when the terminal is too narrow for the line" {
    fake_terminal
    progress_terminal_size() { printf '24 30\n'; }

    progress_start "Homebrew" 2> "${CAPTURE}"

    [ -z "${_progress_pid}" ]
    [ ! -s "${CAPTURE}" ]
}

# --- progress_start / progress_stop ------------------------------------------

@test "progress_start: prints nothing and starts nothing without a terminal" {
    progress_start "Homebrew" 2> "${CAPTURE}"
    progress_stop 2>> "${CAPTURE}"

    [ -z "${_progress_pid}" ]
    [ ! -s "${CAPTURE}" ]
}

@test "progress_start: reserves the bottom row, draws there, progress_stop gives it back" {
    local pid drawn

    fake_terminal

    progress_start "Homebrew" 2>> "${CAPTURE}"
    pid="${_progress_pid}"
    sleep 0.3
    progress_stop 2>> "${CAPTURE}"

    drawn="$(< "${CAPTURE}")"

    [[ "${drawn}" == *"${LOG_ESCAPE}[1;23r"* ]]
    [[ "${drawn}" == *"${LOG_ESCAPE}[24;1H"*"Homebrew"* ]]
    [[ "${drawn}" == *"${LOG_ESCAPE}[r${LOG_ESCAPE}[24;1H${LOG_ESCAPE}[K"* ]]
    [ -z "${_progress_pid}" ]
    ! kill -0 "${pid}" 2> /dev/null
}

@test "progress_loop: the trail shows up on the end, and the loop leaves with it" {
    local pid \
          status=0

    progress_loop "Homebrew" 24 "" 0 2> "${CAPTURE}" &
    pid="$!"
    sleep 0.3
    kill "${pid}"
    wait "${pid}" || status="$?"

    # The whole bar without a percentage: the first frame has the head in the last cell.
    progress_frame 0 "Homebrew" "" $(( PROGRESS_BAR_WIDTH - 1 ))
    [[ "$(< "${CAPTURE}")" == *"${REPLY}"* ]]
    # A few frames later it is in its bounce: its head + 1, + the width of the bar while it rises.
    [ "${status}" -gt 0 ]
    [ $(( (status - 1) % PROGRESS_BAR_WIDTH )) -ge $(( PROGRESS_BAR_WIDTH - 1 - PROGRESS_REBOUND )) ]
}

@test "progress_loop: no trail without two cells to bounce in, and none for the loop after it" {
    local pid \
          status=0

    # 4% of the bar is a cell: the trail has nowhere to go.
    progress_loop "Homebrew" 24 4 9 2> "${CAPTURE}" &
    pid="$!"
    sleep 0.2
    kill "${pid}"
    wait "${pid}" || status="$?"

    progress_frame 0 "Homebrew" 4
    [[ "$(< "${CAPTURE}")" == *"${REPLY}"* ]]
    [ "${status}" -eq 0 ]
}

@test "progress_loop: goes on from the trail it is given, snaps onto the new end when kicked, and leaves with where it is" {
    # <percentage>|<trail>|<kick>|<the head in each frame>|<the trail it leaves with>
    # 50% fills 14 cells, 67% 18. A trail is its head + 1, + the width of the bar while it rises. It
    # shows up on the wall, bounces back three cells, slower and slower, and falls back, faster and
    # faster. A loop after it goes on with its bounce. Kicked at cell 7, it snaps onto the new wall
    # and bounces there.
    local cases=(
        "50|0|0|13 11 10 10 11 13 11 10 10|11"
        "50|40|0|10 10 11 13 11 10 10 11|12"
        "67|8|1|17 15 14 14 15 17 15 14|43"
        "4|9|1||0"
    ) \
    entry percent trail kick expected left heads frames drawn code

    ANIMATION_GRAVITY=500

    for entry in "${cases[@]}"; do
        IFS='|' read -r percent trail kick expected left <<< "${entry}"
        read -r -a heads <<< "${expected}"
        frames="${#heads[@]}"
        (( frames > 0 )) || frames=3
        code=0

        # Notes the head of each frame, and ends the loop after them with its trail, as the TERM
        # trap would.
        drawn="$(
            progress_frame() {
                [[ -z "${4:-}" ]] || printf '%s ' "${4}"
                REPLY=""
            }
            sleep() {
                count=$(( ${count:-0} + 1 ))
                (( count < frames )) || exit "${trail}"
            }
            progress_loop "Homebrew" 24 "${percent}" "${trail}" "${kick}" 2> /dev/null
        )" || code="$?"

        [ "${drawn% }" == "${expected}" ] || { echo "${percent}% from ${trail}, kick ${kick}: '${drawn}'"; return 1; }
        [ "${code}" -eq "${left}" ] || { echo "${percent}% from ${trail}, kick ${kick}: leaves with ${code}"; return 1; }
    done
}

@test "progress_halt: keeps the trail, so that the next line goes on from there" {
    # Stands in for the loop: it leaves with a trail when it is ended.
    ( trap 'exit 7' TERM; while :; do sleep 0.05; done ) &
    _progress_pid="$!"
    sleep 0.2

    progress_halt

    [ "${_progress_trail}" -eq 7 ]
    [ -z "${_progress_pid}" ]
}

@test "progress_halt: a loop that could not report leaves the trail as it was" {
    sleep 5 &
    _progress_pid="$!"
    _progress_trail=9

    progress_halt

    [ "${_progress_trail}" -eq 9 ]
}

@test "progress_run: the trail goes on over the steps, and snaps onto the new end when a step is done" {
    fake_terminal
    PROGRESS_HOLD=0.2
    progress_steps 2

    # Stands in for the loop: notes the trail and the kick it starts with, leaves with the trail five
    # cells further.
    progress_loop() {
        local trail="${4}"

        echo "${trail}/${5}" >> "${CAPTURE}"
        trap 'exit "$(( trail + 5 ))"' TERM
        while :; do sleep 0.05; done
    }

    progress_run "First" sleep 0.2 2> /dev/null
    progress_run "Second" sleep 0.2 2> /dev/null

    # Two loops per step: one while it runs, one with the new percentage, and a kick, while it is held.
    [ "$(tr '\n' ' ' < "${CAPTURE}")" == "0/0 5/1 10/0 15/1 " ]
}

@test "progress_stop: safe to call twice and without a start" {
    progress_stop
    progress_stop
}

# --- progress_hold ----------------------------------------------------------

@test "progress_hold: waits only while a line is drawn" {
    # <pid of the line>|<what sleep is asked for>
    local cases=(
        "|"
        "4321|slept 0.6"
    ) \
    entry pid expected

    sleep() { echo "slept ${1}"; }
    PROGRESS_HOLD=0.6

    for entry in "${cases[@]}"; do
        IFS='|' read -r pid expected <<< "${entry}"
        _progress_pid="${pid}"

        run progress_hold
        [ "${status}" -eq 0 ]
        [ "${output}" == "${expected}" ] || { echo "pid '${pid}': ${output}"; return 1; }
    done
}

# --- progress_run -----------------------------------------------------------

@test "progress_steps: announces the steps and starts counting again" {
    _progress_done=4

    progress_steps 6

    [ "${_progress_total}" -eq 6 ]
    [ "${_progress_done}" -eq 0 ]
}

@test "progress_steps_of: announces one step for each progress_run call in the function" {
    three_steps() {
        progress_run "First" true
        # progress_run "a comment is no call" true
        echo "progress_run in a text is no call"
        progress_run "Second" true
        progress_run "Third" true
    }
    no_steps() { :; }

    progress_steps_of three_steps
    [ "${_progress_total}" -eq 3 ]

    _progress_done=2
    progress_steps_of no_steps
    [ "${_progress_total}" -eq 0 ]
    [ "${_progress_done}" -eq 0 ]
}

@test "progress_run: counts a step that succeeds, not one that fails" {
    progress_steps 2

    progress_run "First" true
    [ "${_progress_done}" -eq 1 ]

    progress_run "Second" false || true
    [ "${_progress_done}" -eq 1 ]
}

@test "progress_run: the line shows the percentage, and the new one while it is held" {
    local drawn

    fake_terminal
    PROGRESS_HOLD=0.3
    progress_steps 2

    progress_run "Homebrew" sleep 0.3 2>> "${CAPTURE}"
    drawn="$(< "${CAPTURE}")"

    [[ "${drawn}" == *"   0% Homebrew"*"  50% Homebrew"* ]]
    [[ "${drawn}" != *"  50% Homebrew"*"   0% Homebrew"* ]]
    [ -z "${_progress_pid}" ]
}

@test "progress_run: holds the line of a finished step before stopping it" {
    progress_start() { echo "start"; }
    progress_hold() { echo "hold"; }
    progress_stop() { echo "stop"; }

    run progress_run "Homebrew" echo "step"
    [ "${status}" -eq 0 ]
    [ "${output}" == "start${LOG_NEWLINE}step${LOG_NEWLINE}hold${LOG_NEWLINE}stop" ]
}

@test "progress_run: runs the command with its arguments, output unchanged" {
    run progress_run "Greeting" printf '%s-%s\n' "hello" "big world"
    [ "${status}" -eq 0 ]
    [ "${output}" == "hello-big world" ]
}

@test "progress_run: returns the status of the command" {
    fail_with() { return "${1}"; }

    run progress_run "Failing" fail_with 7
    [ "${status}" -eq 7 ]
}

@test "progress_run: the line is gone when the command is done" {
    fake_terminal

    progress_run "Homebrew" sleep 0.2 2>> "${CAPTURE}"

    [ -z "${_progress_pid}" ]
    [[ "$(< "${CAPTURE}")" == *"${LOG_ESCAPE}[r"* ]]
}

# --- animation_load / animation_frame --------------------------------

@test "progress_set_styles: the stages of a piece that fades in are its color made darker, the first one faint" {
    (( ${#PROGRESS_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    run env LOG_COLOR="always" LOG_PALETTE="rose_pine_moon" COLORTERM="truecolor" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[2]}\" \"\${ANIMATION_FADES[@]:6:3}\"
    "
    [ "${status}" -eq 0 ]

    # The third color of the trail is blue, 62;143;176 in this palette. Its stages are at a quarter,
    # a half and three quarters of it.
    [ "${lines[0]}" == "${LOG_ESCAPE}[38;2;62;143;176m" ]
    [ "${lines[1]}" == "${LOG_ESCAPE}[2;38;2;15;35;44m" ]
    [ "${lines[2]}" == "${LOG_ESCAPE}[38;2;31;71;88m" ]
    [ "${lines[3]}" == "${LOG_ESCAPE}[38;2;46;107;132m" ]
}

@test "progress_set_styles: each piece of the logo has a color of its own, and brings its part of the line in it" {
    run env LOG_COLOR="always" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        animation_load '${SMALL_LOGO}' '${SMALL_ANIMATION}'
        # Long after every piece rests, whatever its pace.
        animation_frame 99 bar
        printf '%s' \"\${REPLY}\"
        animation_frame 99 flash
        printf '%s' \"\${REPLY}\"
    "
    [ "${status}" -eq 0 ]

    # The lines that are not blank: the two rows of the logo and the line, then the same again.
    local row="${lines[1]#  }" \
          line="${lines[2]#  }" \
          flash="${lines[5]#  }"
    local of_b="${row%%A*}" \
          of_a="${row#*A}" \
          of_c="${row#*B }" \
          start="${line%%▀*}" \
          brought="${line#*▀▀}" \
          first="${flash%%▀*}" \
          second="${flash#*▀▀}"

    of_a="${of_a%%B*}"
    of_c="${of_c%%C*}"

    [[ "${row}" == "${LOG_ESCAPE}[38;"*"mA${LOG_ESCAPE}[38;"*"mB ${LOG_ESCAPE}[38;"*"mC${LOG_ESCAPE}[0m" ]]
    [ "${of_a}" != "${of_b}" ]
    [ "${of_b}" != "${of_c}" ]
    [ "${of_a}" != "${of_c}" ]

    # The line is two runs: the part from the start, then the part of piece c in the color of c.
    [ "${brought%%▀*}" == "${of_c}" ]
    [ "${start}" != "${of_c}" ]

    # The flash: both parts in one color, which is not the color of the part from the start.
    [ "${first}" == "${second%%▀*}" ]
    [ "${first}" != "${start}" ]
}

# --- progress_banner --------------------------------------------------------

@test "progress_banner: plain logo, headline and subtitle without a terminal, set apart by blank lines" {
    progress_banner "${LOGO}" ".dotfiles Installer" "Install Mac software" 2> "${CAPTURE}"

    {
        sed 's/^/  /' "${LOGO}"
        printf '\n  .dotfiles Installer\n\n  Install Mac software\n\n'
    } > "${BATS_TEST_TMPDIR}/expected"

    cmp "${CAPTURE}" "${BATS_TEST_TMPDIR}/expected"
}

@test "progress_banner: headline and subtitle remain when the logo is missing" {
    progress_banner "${BATS_TEST_TMPDIR}/missing.txt" ".dotfiles Installer" "Install Mac software" 2> "${CAPTURE}"

    printf '\n  .dotfiles Installer\n\n  Install Mac software\n\n' > "${BATS_TEST_TMPDIR}/expected"

    cmp "${CAPTURE}" "${BATS_TEST_TMPDIR}/expected"
}

@test "progress_banner: the first piece starts at the top, the last frame is the plain text below the headroom and a row lower" {
    # The canvas is the two rows of headroom, the two rows of the logo and the row of the line.
    local plain animated tail redraw="${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[5A${LOG_ESCAPE}[J" \
          shown="${LOG_ESCAPE}[?2026l" \
          blank="${LOG_NEWLINE}"

    plain="$(progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}" 2>&1)"
    fake_terminal
    # Room for the logo at its own size, not at twice its size.
    progress_terminal_size() { printf '10 80\n'; }
    # The indent of 2 the plain banner has: centering has a test of its own.
    progress_center() { REPLY="${PROGRESS_INDENT}"; }
    animated="$(progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}" 2>&1)"

    # Before the first move back to the top: the canvas with the part of the line that is there
    # from the start. After it, held until it is shown: the first frame, the first piece set in the
    # top row, at the fourth column of the terminal.
    [[ "${animated}" == "${blank}${blank}${blank}${blank}  ▀▀${LOG_NEWLINE}${redraw}"* ]]
    [[ "${animated#*"${redraw}"}" == "${LOG_ESCAPE}[4GB${LOG_NEWLINE}${blank}${blank}${blank}  ▀▀${LOG_NEWLINE}"* ]]
    # At scale 1 the 3 blank rows above the logo already match ANIMATION_TOP_PADDING=3.
    tail="${animated##*"${redraw}"}"
    [ "${tail/"${shown}"/}" == "${blank}${blank}${blank}${plain}" ]
}

@test "progress_set_styles: the rows of the logo once in place, from white through orange and the colors of its pieces back to white" {
    # The styles of the rows from the top, in this palette: white, the orange of the logo, the pink,
    # blue and cyan of the pieces, Claude Code's lavender and white.
    local cases=(
        "38;2;255;255;255"
        "38;2;223;142;29"
        "38;2;234;154;151"
        "38;2;62;143;176"
        "38;2;156;207;216"
        "38;2;177;185;249"
        "38;2;255;255;255"
    ) \
    index

    run env LOG_COLOR="always" LOG_PALETTE="rose_pine_moon" COLORTERM="truecolor" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        printf '%s\n' \"\${ANIMATION_ROW_STYLES[@]}\"
    "
    [ "${status}" -eq 0 ]
    [ "${#lines[@]}" -eq "${#cases[@]}" ]

    for (( index = 0; index < ${#cases[@]}; index++ )); do
        [ "${lines[index]}" == "${LOG_ESCAPE}[${cases[index]}m" ] ||
            { echo "row ${index}: '${lines[index]}'"; return 1; }
    done
}

@test "progress_banner: the logo ends with a color for each row, the headline in the bright yellow of specify's tagline, in bold" {
    local redraw="${LOG_ESCAPE}[5A${LOG_ESCAPE}[J" \
          blank="${LOG_NEWLINE}" \
          first_row \
          second_row \
          headline_style

    run env LOG_COLOR="always" TERM="xterm" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        log_stderr_is_terminal() { return 0; }
        # Room for the logo at its own size, not at twice its size.
        progress_terminal_size() { printf '10 80\n'; }
        # The indent of 2: centering has a test of its own.
        progress_center() { REPLY=\"\${PROGRESS_INDENT}\"; }
        animation_wait() { :; }
        printf '%s\n%s\n%s\n' \"\${PROGRESS_SGR_ROWS[0]}\" \"\${PROGRESS_SGR_ROWS[1]}\" \"\${PROGRESS_SGR_HEADLINE}\"
        progress_banner '${SMALL_LOGO}' '.dotfiles Installer' 'Install Mac software' '${SMALL_ANIMATION}'
    "
    [ "${status}" -eq 0 ]
    first_row="${lines[0]}"
    second_row="${lines[1]}"
    headline_style="${lines[2]}"

    # The styles of the first two rows (3 blank lines above match ANIMATION_TOP_PADDING=3).
    [[ "${output##*"${redraw}"}" == "${blank}${blank}${blank}  ${first_row}A  C${LOG_ESCAPE}[0m${blank}  ${second_row}AB C${LOG_ESCAPE}[0m${blank}"* ]]
    # The terminal's own bright yellow, as Rich's bright_yellow is.
    [ "${headline_style}" == "${LOG_ESCAPE}[${LOG_ATTRIBUTE_BOLD};93m" ]
    [[ "${output}" == *"  ${headline_style}.dotfiles Installer${LOG_ESCAPE}[0m"* ]]
}

@test "progress_banner_scale: up to the largest size the terminal has room for, at most PROGRESS_BANNER_SCALE" {
    # The small logo is 2 rows of 4 columns behind an indent of 2. At its own size the canvas is the
    # two rows of headroom, its rows and the row of the line, with a row for the cursor below: 6 rows
    # of 6 columns. At twice its size twice that canvas and a column for the shadow: 11 rows of 11.
    # <largest scale>|<rows and columns>|<scale, none without room>
    local cases=(
        "2|11 11|2"
        "2|10 11|1"
        "2|11 10|1"
        "2|6 6|1"
        "2|5 6|none"
        "2|6 5|none"
        "1|11 11|1"
    ) \
    entry size expected scale

    fake_terminal
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r PROGRESS_BANNER_SCALE size expected <<< "${entry}"
        progress_terminal_size() { printf '%s\n' "${size}"; }
        ANIMATION_SCALE=0
        scale="none"

        if progress_banner_scale "${#ANIMATION_ART[@]}"; then
            scale="${ANIMATION_SCALE}"
        fi
        [ "${scale}" == "${expected}" ] || { echo "${entry}: ${scale}"; return 1; }
    done
}

@test "progress_banner: on a terminal with room the logo plays at twice its size, centered, and ends with specify's shadow" {
    # The canvas is twice the two rows of headroom, the row of the logo and the row of the line. Of
    # the 80 columns the logo, 5 at twice its size with its shadow, starts after 37 blanks; the
    # headline of 19 characters and the subtitle of 20, each centered on its own, after 30.
    local redraw="${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[6A${LOG_ESCAPE}[J" \
          animated \
          logo \
          text

    printf -v logo '%37s' ""
    printf -v text '%30s' ""
    printf '▀▀\n' > "${BATS_TEST_TMPDIR}/bar.txt"
    fake_terminal

    animated="$(progress_banner "${BATS_TEST_TMPDIR}/bar.txt" ".dotfiles Installer" "Install Mac software" 2>&1)"

    [[ "${animated##*"${redraw}"}" == "${LOG_NEWLINE}${LOG_NEWLINE}${LOG_NEWLINE}${logo}████╗${LOG_NEWLINE}${logo}╚═══╝${LOG_NEWLINE}"* ]]
    [[ "${animated}" == *"${LOG_NEWLINE}${text}.dotfiles Installer${LOG_NEWLINE}${LOG_NEWLINE}${text}Install Mac software" ]]
}

@test "progress_center: the blanks that center a text on a terminal, as specify centers its banner, the indent anywhere else" {
    # <columns>|<width>|<reach>|<blanks>: half of what the line leaves, rounded down, never so many
    # that the reach runs past the end of the line, and none where the text is wider than the line.
    local cases=(
        "80|34|34|23"
        "80|69|73|5"
        "75|69|73|2"
        "81|20|20|30"
        "10|20|20|0"
    ) \
    entry line width reach expected

    fake_terminal

    for entry in "${cases[@]}"; do
        IFS='|' read -r line width reach expected <<< "${entry}"
        progress_terminal_size() { printf '24 %s\n' "${line}"; }

        progress_center "${width}" "${reach}"
        [ "${#REPLY}" -eq "${expected}" ] || { echo "${entry}: '${REPLY}'"; return 1; }
        [ -z "${REPLY// /}" ] || { echo "${entry}: '${REPLY}' is not blank"; return 1; }
    done

    # Without a terminal there is no width to center in: the indent.
    log_stderr_is_terminal() { return 1; }
    progress_center 34
    [ "${REPLY}" == "${PROGRESS_INDENT}" ]
}

@test "progress_banner: printed at once when the logo does not fit the terminal" {
    # The logo is 7 rows of up to 58 columns behind an indent of 2. Above it are the two rows of
    # headroom, below it the row of the line and the row the cursor rests in.
    local cases=(
        "11 60|yes"
        "10 60|no"
        "11 59|no"
    ) \
    entry size animated

    fake_terminal

    for entry in "${cases[@]}"; do
        IFS='|' read -r size animated <<< "${entry}"
        progress_terminal_size() { printf '%s\n' "${size}"; }

        run progress_banner "${LOGO}" ".dotfiles Installer" "Install Mac software"

        if [[ "${animated}" == "yes" ]]; then
            [[ "${output}" == *"${LOG_ESCAPE}["* ]] || { echo "${size}: not animated"; return 1; }
        else
            [[ "${output}" != *"${LOG_ESCAPE}"* ]] || { echo "${size}: animated"; return 1; }
        fi
    done
}

@test "progress_banner: PROGRESS_ANIMATE=0 prints the settled logo immediately without playing animation_play" {
    local played=0

    fake_terminal
    progress_terminal_size() { printf '30 100\n'; }
    animation_play() { played=1; }
    PROGRESS_ANIMATE=0

    run progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}"
    [ "${status}" -eq 0 ]
    [ "${played}" -eq 0 ]
    [[ "${output}" == *".dotfiles Installer"* ]]
    [[ "${output}" == *"Install Mac software"* ]]
    # Settled logo printed with no cursor-up / synchronized-frame animation sequences.
    [[ "${output}" != *"${LOG_ESCAPE}[?2026h"* ]]
}

@test "progress_banner: plays PROGRESS_SOUND_BANNER only when the logo animation runs" {
    # <case>|<expected sound>
    local cases=(
        "animated|banner.mp3"
        "disabled|"
        "notty|"
        "small|"
    ) \
    entry case_name expected played

    for entry in "${cases[@]}"; do
        IFS='|' read -r case_name expected <<< "${entry}"
        played=""
        fake_terminal
        PROGRESS_ANIMATE=1
        PROGRESS_SOUND_BANNER="banner.mp3"
        progress_terminal_size() { printf '30 100\n'; }
        progress_play_sound() { [[ -z "${1:-}" ]] || played+="${1}"; }
        animation_play() { :; }

        case "${case_name}" in
            disabled) PROGRESS_ANIMATE=0 ;;
            notty) log_stderr_is_terminal() { return 1; } ;;
            small) progress_terminal_size() { printf '4 4\n'; } ;;
        esac

        progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}" 2> /dev/null
        [ "${played}" == "${expected}" ] ||
            { echo "${case_name}: sound '${played}', want '${expected}'"; return 1; }
    done
}

# --- progress_confirm -------------------------------------------------------

# usage: typed <keys>  (REPLY: the characters a terminal sends for them)
# E is Enter, X is Esc, U, D and R are the arrows up, down and to the right, u and d the arrows up and
# down of a terminal that is left in the application mode of its keys.
typed() {
    REPLY="${1//E/${LOG_NEWLINE}}"
    REPLY="${REPLY//X/${LOG_ESCAPE}}"
    REPLY="${REPLY//U/${LOG_ESCAPE}[A}"
    REPLY="${REPLY//D/${LOG_ESCAPE}[B}"
    REPLY="${REPLY//R/${LOG_ESCAPE}[C}"
    REPLY="${REPLY//u/${LOG_ESCAPE}OA}"
    REPLY="${REPLY//d/${LOG_ESCAPE}OB}"
}

@test "progress_confirm: yes without a question when nobody can answer" {
    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < /dev/null
    [ "${status}" -eq 0 ]
    [ -z "${output}" ]
}

@test "progress_confirm: shows the question and both choices, yes selected" {
    progress_interactive() { return 0; }

    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" <<< "n"
    [ "${lines[0]}" == "Choose an action:" ]
    [ "${lines[1]}" == "❯ y    Install .dotfiles (default)" ]
    [ "${lines[2]}" == "  n    Do nothing" ]
    [[ "${output}" != *"${LOG_ESCAPE}"* ]]
}

@test "progress_confirm: the arrows select, Enter takes what is selected, y says yes, n no, other keys are skipped" {
    # <keys typed, see typed>|<status>. No key at all is the end of the input. There is no choice
    # above the first one or below the last one to go on to.
    local cases=(
        "E|0"
        "y|0"
        "Y|0"
        "n|1"
        "N|1"
        "xy|0"
        "xn|1"
        "|1"
        "DE|1"
        "UE|0"
        "DUE|0"
        "DDE|1"
        "UDE|1"
        "dE|1"
        "duE|0"
        "Dy|0"
        "Un|1"
        "D|1"
        "RE|0"
        "Xn|1"
        "XE|0"
        "XDE|1"
    ) \
    entry keys expected

    progress_interactive() { return 0; }
    fake_terminal

    for entry in "${cases[@]}"; do
        IFS='|' read -r keys expected <<< "${entry}"
        typed "${keys}"

        run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < <(printf '%s' "${REPLY}")
        [ "${status}" -eq "${expected}" ] || { echo "keys '${keys}': status ${status}, want ${expected}"; return 1; }
    done
}

@test "progress_confirm: an arrow and the key of a choice move the pointer, both choices are drawn over the ones before" {
    local redraw="${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[2A${LOG_ESCAPE}[J" \
          end="${LOG_ESCAPE}[?2026l"

    progress_interactive() { return 0; }
    fake_terminal
    PROGRESS_POINTER_MS=0
    typed "DUn"

    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < <(printf '%s' "${REPLY}")
    [ "${lines[3]}" == "${redraw}  y    Install .dotfiles (default)" ]
    [ "${lines[4]}" == "❯ n    Do nothing" ]
    [ "${lines[5]}" == "${end}${redraw}❯ y    Install .dotfiles (default)" ]
    [ "${lines[6]}" == "  n    Do nothing" ]
    [ "${lines[7]}" == "${end}${redraw}  y    Install .dotfiles (default)" ]
    [ "${lines[8]}" == "❯ n    Do nothing" ]
    [ "${lines[9]}" == "${end}" ]
    [ "${#lines[@]}" -eq 10 ]
}

@test "progress_select: keeps the pointer at col 1, pushes the selected text right, and bounces it back" {
    local redraw="${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[2A${LOG_ESCAPE}[J" \
          end="${LOG_ESCAPE}[?2026l"

    progress_interactive() { return 0; }
    fake_terminal
    animation_wait() { :; }
    PROGRESS_POINTER_MS=30
    typed "DUE"

    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < <(printf '%s' "${REPLY}")
    [ "${status}" -eq 0 ]
    # Resting initial state at original columns.
    [ "${lines[1]}" == "❯ y    Install .dotfiles (default)" ]
    [ "${lines[2]}" == "  n    Do nothing" ]
    # Down: pointer stays at col 1 on no; text pushes +1, +2, bounces +1, rests 0.
    [ "${lines[3]}" == "${redraw}  y    Install .dotfiles (default)" ]
    [ "${lines[4]}" == "❯  n    Do nothing" ]
    [ "${lines[6]}" == "❯   n    Do nothing" ]
    [ "${lines[8]}" == "❯  n    Do nothing" ]
    [ "${lines[10]}" == "❯ n    Do nothing" ]
    # Up: pointer stays at col 1 on yes; text pushes +1, +2, bounces +1, rests 0.
    [ "${lines[11]}" == "${end}${redraw}❯  y    Install .dotfiles (default)" ]
    [ "${lines[13]}" == "${end}${redraw}❯   y    Install .dotfiles (default)" ]
    [ "${lines[15]}" == "${end}${redraw}❯  y    Install .dotfiles (default)" ]
    [ "${lines[17]}" == "${end}${redraw}❯ y    Install .dotfiles (default)" ]
}

@test "progress_confirm: a terminal that cannot move the cursor skips the arrows and draws nothing over" {
    progress_interactive() { return 0; }
    fake_terminal
    TERM="dumb"
    typed "DE"

    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < <(printf '%s' "${REPLY}")
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"${LOG_ESCAPE}"* ]]
}

# --- the question while it waits: a star and a glow ---------------------------

@test "progress_glow: a band of three letters at full light, as on the working line of Claude Code, none beyond" {
    # <distance>|<light in percent>
    local cases=(
        "-3|0"
        "-2|0"
        "-1|100"
        "0|100"
        "1|100"
        "2|0"
        "3|0"
    ) \
    entry distance light

    for entry in "${cases[@]}"; do
        IFS='|' read -r distance light <<< "${entry}"

        progress_glow "${distance}"
        [ "${REPLY}" == "${light}" ] || { echo "distance ${distance}: '${REPLY}'"; return 1; }
    done
}

@test "progress_ask_frame: the star grows to its full shape and back in 20 frames, slower at both ends" {
    # <frame>|<star>
    local cases=(
        "0|·"
        "2|·"
        "3|✢"
        "4|✳"
        "5|✶"
        "6|✶"
        "7|✻"
        "8|✽"
        "12|✽"
        "13|✻"
        "15|✶"
        "16|✳"
        "17|✢"
        "18|·"
        "19|·"
        "20|·"
        "23|✢"
    ) \
    entry frame star

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame star <<< "${entry}"

        progress_ask_frame "${frame}" "Choose an action:"
        [ "${REPLY}" == "${star} Choose an action:" ] || { echo "frame ${frame}: '${REPLY}'"; return 1; }
    done
}

# Stands in for the styles of a question that waits: the distance from the head of the glow each one
# is for, . for a letter out of its reach, and (n) for frame n of a glow of the whole question.
stand_in_ask_styles() {
    local index

    PROGRESS_SGR_GLOW=("[-3]" "[-2]" "[-1]" "[0]" "[1]" "[2]" "[3]" "[.]")
    PROGRESS_SGR_PULSE=()
    for (( index = 0; index < ${#PROGRESS_PULSE[@]}; index++ )); do
        PROGRESS_SGR_PULSE[index]="(${index})"
    done
}

@test "progress_ask_frame: the glow runs from the last letter to the first twice, then the whole question glows three times and rests" {
    # <frame>|<the question, each run of letters behind its style, see stand_in_ask_styles>
    # A run over 8 letters takes (8 + 2 × 3) × 2 = 28 frames. After two runs, 56 frames, the whole
    # question glows three times, 20 frames each, and rests 4 frames: 120 frames in all.
    local cases=(
        "0|[.]abcdefg[3]h"
        "1|[.]abcdefg[3]h"
        "2|[.]abcdef[3]g[2]h"
        "6|[.]abcd[3]e[2]f[1]g[0]h"
        "20|[0]a[-1]b[-2]c[-3]d[.]efgh"
        "27|[-3]a[.]bcdefgh"
        "28|[.]abcdefg[3]h"
        "55|[-3]a[.]bcdefgh"
        "56|(0)abcdefgh"
        "66|(10)abcdefgh"
        "76|(0)abcdefgh"
        "115|(19)abcdefgh"
        "116|[.]abcdefgh"
        "119|[.]abcdefgh"
        "120|[.]abcdefg[3]h"
    ) \
    entry frame expected

    [ "${#PROGRESS_PULSE[@]}" -eq 20 ] || { echo "a glow of the whole question is not 20 frames"; return 1; }
    stand_in_ask_styles

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        progress_ask_frame "${frame}" "abcdefgh"
        [ "${REPLY#* }" == "${expected}" ] || { echo "frame ${frame}: '${REPLY#* }'"; return 1; }
    done
}

@test "progress_ask_frame: the star has the color of a letter the glow is not on, also while the whole question glows" {
    # <frame>|<star>: while the glow runs, while the whole question glows, while it rests.
    local cases=(
        "6|✶"
        "66|✶"
        "116|✳"
    ) \
    entry frame star

    stand_in_ask_styles

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame star <<< "${entry}"

        progress_ask_frame "${frame}" "abcdefgh"
        [[ "${REPLY}" == "[.]${star} "* ]] || { echo "frame ${frame}: '${REPLY}'"; return 1; }
    done
}

@test "progress_mix: the color that share of the way to the light, in 256 colors cube and grayscale, the attribute kept" {
    # <style>|<light>|<percent>|<mixed>, each without the escape sequence around it. The fourth light
    # is darker in a channel. In the color cube 172 is 4, 2, 0 and 188 is 4, 4, 4: halfway is 4, 3, 2.
    # Grayscale ramp (232-255) mixes along the 24 steps; cube-to-grayscale maps grayscale onto the
    # cube diagonal; standard palette (0-15) keeps its index; trailing SGR attributes do not error.
    local cases=(
        "38;2;223;142;29|38;2;224;222;244|0|38;2;223;142;29"
        "38;2;223;142;29|38;2;224;222;244|50|38;2;223;182;136"
        "38;2;223;142;29|38;2;224;222;244|100|38;2;224;222;244"
        "38;2;234;157;52|38;2;202;211;245|50|38;2;218;184;148"
        "1;38;2;223;142;29|1;38;2;224;222;244|50|1;38;2;223;182;136"
        "38;5;172|38;5;188|0|38;5;172"
        "38;5;172|38;5;188|50|38;5;180"
        "1;38;5;172|1;38;5;188|100|1;38;5;188"
        "38;5;232|38;5;255|0|38;5;232"
        "38;5;232|38;5;255|50|38;5;243"
        "38;5;232|38;5;255|100|38;5;255"
        "1;38;5;232|1;38;5;255|50|1;38;5;243"
        "38;5;172|38;5;255|50|38;5;180"
        "38;5;255|38;5;172|50|38;5;223"
        "38;5;7|38;5;15|50|38;5;7"
        "1;38;5;7|1;38;5;188|50|1;38;5;7"
        "38;5;172;1|38;5;188|50|38;5;180"
        "1;93|1;97|50|1;93"
    ) \
    entry style light percent mixed

    for entry in "${cases[@]}"; do
        IFS='|' read -r style light percent mixed <<< "${entry}"

        progress_mix "${LOG_ESCAPE}[${style}m" "${LOG_ESCAPE}[${light}m" "${percent}"
        [ "${REPLY}" == "${LOG_ESCAPE}[${mixed}m" ] || { echo "${entry}: '${REPLY}'"; return 1; }
    done

    # Without colors a style is empty.
    progress_mix "" "" 50
    [ -z "${REPLY}" ]
}

@test "progress_set_styles: a question that waits is the orange of the logo, not bold, a letter lit towards a paler orange as far as progress_glow says" {
    # The first piece of the logo is 223;142;29 in this palette. Its full light, 40 percent of the
    # way to the text color 224;222;244, is 223;174;115. From three letters behind the head of the
    # glow to three ahead of it, then a letter out of its reach.
    local cases=(
        "223;164;89"
        "223;167;97"
        "223;170;106"
        "223;174;115"
        "223;170;106"
        "223;167;97"
        "223;164;89"
        "223;142;29"
    ) \
    index

    run env LOG_COLOR="always" LOG_PALETTE="rose_pine_moon" COLORTERM="truecolor" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        # Stands in for the shape of the glow: ten percent less for each letter from its head.
        progress_glow() { REPLY=\$(( 100 - 10 * \${1#-} )); }
        progress_set_styles
        printf '%s\n' \"\${PROGRESS_SGR_TRAIL[0]}\" \"\${PROGRESS_SGR_GLOW[@]}\"
    "
    [ "${status}" -eq 0 ]
    [ "${#lines[@]}" -eq "$(( ${#cases[@]} + 1 ))" ]

    # A letter the glow is not on has the color of the first piece of the logo.
    [ "${lines[0]}" == "${LOG_ESCAPE}[38;2;${cases[${#cases[@]} - 1]}m" ]

    for (( index = 0; index < ${#cases[@]}; index++ )); do
        [ "${lines[index + 1]}" == "${LOG_ESCAPE}[38;2;${cases[index]}m" ] ||
            { echo "style ${index}: '${lines[index + 1]}'"; return 1; }
    done
}

@test "progress_set_styles: the whole question glows from the orange of the logo to a paler orange and back, as PROGRESS_PULSE says each frame" {
    # <light in percent>|<color>: the orange, halfway, the full light.
    local cases=(
        "0|223;142;29"
        "50|223;158;72"
        "100|223;174;115"
    ) \
    entry light color index found

    run env LOG_COLOR="always" LOG_PALETTE="rose_pine_moon" COLORTERM="truecolor" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        printf '%s\n' \"\${PROGRESS_SGR_PULSE[@]}\"
    "
    [ "${status}" -eq 0 ]
    [ "${#lines[@]}" -eq "${#PROGRESS_PULSE[@]}" ]
    # A glow starts and ends at the orange: the next one is seen apart.
    [ "${PROGRESS_PULSE[0]}" -eq 0 ]
    [ "${PROGRESS_PULSE[${#PROGRESS_PULSE[@]} - 1]}" -eq 0 ]

    for entry in "${cases[@]}"; do
        IFS='|' read -r light color <<< "${entry}"
        found=0

        for (( index = 0; index < ${#PROGRESS_PULSE[@]}; index++ )); do
            (( PROGRESS_PULSE[index] == light )) || continue
            found=1
            [ "${lines[index]}" == "${LOG_ESCAPE}[38;2;${color}m" ] ||
                { echo "frame ${index}: '${lines[index]}'"; return 1; }
        done

        (( found )) || { echo "no frame at ${light} percent"; return 1; }
    done
}

@test "progress_ask_animated: only with colors, on a terminal with a row for each line and wider than the lines" {
    # <colors>|<TERM>|<rows and columns of the terminal>|<status>
    # The widest line is the default choice: 36 columns, and one to spare.
    local cases=(
        "on|xterm|24 80|0"
        "off|xterm|24 80|1"
        "on|dumb|24 80|1"
        "on|xterm|4 80|1"
        "on|xterm|5 80|0"
        "on|xterm|24 36|1"
        "on|xterm|24 37|0"
    ) \
    entry colors size expected status

    (( ${#PROGRESS_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    log_stderr_is_terminal() { return 0; }
    progress_terminal_size() { printf '%s\n' "${size}"; }

    for entry in "${cases[@]}"; do
        IFS='|' read -r colors TERM size expected <<< "${entry}"
        LOG_SGR_RESET=""
        [[ "${colors}" == "off" ]] || LOG_SGR_RESET="${LOG_ESCAPE}[0m"

        status=0
        progress_ask_animated "Choose an action:" "Install .dotfiles" "Do nothing" || status="$?"
        [ "${status}" -eq "${expected}" ] || { echo "${entry}: status ${status}"; return 1; }
    done
}

@test "progress_ask_loop: draws the frames on the row of the question, the cursor back where it was" {
    local pid drawn later tries

    # Three frames later the star has its next shape.
    progress_ask_frame 3 "Choose an action:"
    later=$'\r'"${REPLY}${LOG_ESCAPE}[K${LOG_ESCAPE}8"

    progress_ask_loop "Choose an action:" 2> "${CAPTURE}" &
    pid="$!"
    # Until that frame is drawn, five seconds at most: a busy machine draws later.
    for (( tries = 0; tries < 50; tries++ )); do
        [[ "$(< "${CAPTURE}")" != *"${later}"* ]] || break
        sleep 0.1
    done
    kill "${pid}"
    wait "${pid}" || true

    drawn="$(< "${CAPTURE}")"

    progress_ask_frame 0 "Choose an action:"
    [[ "${drawn}" == "${LOG_ESCAPE}7${LOG_ESCAPE}[4A"$'\r'"${REPLY}${LOG_ESCAPE}[K${LOG_ESCAPE}8"* ]]
    [[ "${drawn}" == *"${later}"* ]]
}

@test "progress_confirm: the question is animated while it waits, not while the choices are drawn, and ends as it is without" {
    local asked="${LOG_ESCAPE}7${LOG_ESCAPE}[4A"$'\r'"Choose an action:${LOG_ESCAPE}[0m${LOG_ESCAPE}[K${LOG_ESCAPE}8" \
          status=0 \
          drawn

    (( ${#PROGRESS_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    progress_interactive() { return 0; }
    fake_terminal
    # Colors are on: the glow is one.
    LOG_SGR_RESET="${LOG_ESCAPE}[0m"
    # Stands in for the loop: notes that it draws, until it is ended. It ends on its own after five
    # seconds: a loop that is left behind then fails the test instead of holding it.
    progress_ask_loop() {
        local tick

        trap 'exit 0' TERM

        for (( tick = 0; tick < 100; tick++ )); do
            printf 'glow|' >&2
            sleep 0.05
        done
    }
    # Stands in for the choices: notes whether the question is animated while they are drawn.
    progress_choices() { printf 'choices:%s|' "${_progress_ask_pid:+animated}" >&2; }
    typed "Dn"

    # The keys come late: the question is animated for a moment first.
    progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" \
        < <(sleep 0.3; printf '%s' "${REPLY}") 2> "${CAPTURE}" || status="$?"
    drawn="$(< "${CAPTURE}")"

    [ "${status}" -eq 1 ]
    [[ "${drawn}" == *"glow|"* ]]
    [[ "${drawn}" != *"choices:animated"* ]]
    # The last that is drawn: the question as it is without the animation. The blank line after it
    # ends the capture, and is not read with it.
    [[ "${drawn}" == *"${asked}" ]]
    [ -z "${_progress_ask_pid}" ]
    [ -z "$(jobs -p)" ]
}

@test "progress_ask_draw: updates the settled banner eye cells above the prompt when enabled" {
    local esc="${LOG_ESCAPE}" \
          out

    _progress_banner_eye_up=7
    _progress_banner_eye_col=5
    ANIMATION_RESET="${esc}[0m"
    ANIMATION_SETTLED_EYE_STYLE="${esc}[38;2;177;185;249m"

    out="$(progress_ask_draw "Q" "○○" 2>&1)"
    [[ "${out}" == "${esc}[?2026h${esc}7${esc}[4A"$'\r'"Q${esc}[K${esc}[7A${esc}[5G${esc}[48;2;177;185;249m${esc}[38;2;11;12;17m○○${esc}[0m${esc}8${esc}[?2026l" ]]
}

@test "progress_confirm: switches dot eyes to sad on No and back to normal on Yes" {
    local moods="" \
          stopped=0 \
          status=0

    fake_terminal
    progress_interactive() { return 0; }
    progress_ask_start() { moods+="${4:-normal}|"; _progress_ask_pid="fake"; }
    progress_ask_halt() { _progress_ask_pid=""; }
    progress_ask_stop() { stopped=$(( stopped + 1 )); _progress_ask_pid=""; }
    typed "DUn"

    progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" \
        <<< "${REPLY}" 2> /dev/null || status="$?"

    [ "${status}" -eq 1 ]
    # Initial Yes (normal), Down -> No (sad), Up -> Yes (yes), n -> No (sad), stopped cleanly.
    [ "${moods}" == "normal|sad|yes|sad|" ]
    [ "${stopped}" -eq 1 ]
}

@test "progress_confirm: plays select sound on choice change and yes/no sound on confirmation" {
    # <keys>|<expected status>|<played sounds separated by comma>
    local cases=(
        "E|0|yes.mp3,"
        "y|0|yes.mp3,"
        "Y|0|yes.mp3,"
        "n|1|no.mp3,"
        "N|1|no.mp3,"
        "DE|1|jump.mp3,no.mp3,"
        "DUE|0|jump.mp3,jump.mp3,yes.mp3,"
        "DDE|1|jump.mp3,no.mp3,"
        "UE|0|yes.mp3,"
        "Dy|0|jump.mp3,yes.mp3,"
        "D|1|jump.mp3,"
        "|1|"
    ) \
        entry \
        keys \
        expected_status \
        expected_sounds \
        played \
        status

    fake_terminal
    progress_interactive() { return 0; }
    PROGRESS_POINTER_MS=0
    PROGRESS_SOUND_SELECT="jump.mp3"
    PROGRESS_SOUND_YES="yes.mp3"
    PROGRESS_SOUND_NO="no.mp3"
    progress_play_sound() { [[ -z "${1:-}" ]] || played+="${1},"; }

    for entry in "${cases[@]}"; do
        IFS='|' read -r keys expected_status expected_sounds <<< "${entry}"
        played=""
        status=0
        typed "${keys}"

        progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" \
            < <(printf '%s' "${REPLY}") 2> /dev/null || status="$?"

        [ "${status}" -eq "${expected_status}" ] ||
            { echo "keys '${keys}': status ${status}, want ${expected_status}"; return 1; }
        [ "${played}" == "${expected_sounds}" ] ||
            { echo "keys '${keys}': sounds '${played}', want '${expected_sounds}'"; return 1; }
    done
}

@test "progress_play_sound: detaches background playback without leaving shell jobs" {
    local played="${BATS_TEST_TMPDIR}/played" \
          tries=0

    play_sound() { printf '%s\n' "${1}" > "${played}"; }

    progress_play_sound "jump.mp3"
    [ -z "$(jobs -p)" ]

    while (( tries < 40 )); do
        [[ -s "${played}" ]] && break
        sleep 0.05
        tries=$(( tries + 1 ))
    done

    [ "$(< "${played}")" == "jump.mp3" ]
    progress_sound_stop
}

@test "progress_sound_stop: terminates a still-running background afplay and cleans up its marker" {
    local bin_dir="${BATS_TEST_TMPDIR}/bin" \
          pid_file="${BATS_TEST_TMPDIR}/afplay.pid" \
          sound="${BATS_TEST_TMPDIR}/music.mp3" \
          marker \
          afplay_pid \
          tries=0

    mkdir -p "${bin_dir}"
    touch "${sound}"
    cat > "${bin_dir}/afplay" <<EOF
#!/bin/sh
printf '%s\n' "\$\$" > "${pid_file}"
exec sleep 30
EOF
    chmod +x "${bin_dir}/afplay"
    PATH="${bin_dir}:${PATH}"

    progress_play_sound "${sound}"
    [ "${#_progress_sound_entries[@]}" -eq 1 ]
    marker="${_progress_sound_entries[0]#*:}"
    [ -e "${marker}" ]

    while (( tries < 40 )); do
        [[ -s "${pid_file}" ]] && break
        sleep 0.05
        tries=$(( tries + 1 ))
    done
    [ -s "${pid_file}" ]
    afplay_pid="$(< "${pid_file}")"
    kill -0 "${afplay_pid}"

    progress_sound_stop
    [ "${#_progress_sound_entries[@]}" -eq 0 ]
    [ ! -e "${marker}" ]

    tries=0
    while (( tries < 40 )); do
        kill -0 "${afplay_pid}" 2> /dev/null || break
        sleep 0.05
        tries=$(( tries + 1 ))
    done
    ! kill -0 "${afplay_pid}" 2> /dev/null
}

@test "progress_sound_stop: skips signaling already-finished sounds and is safe when called repeatedly" {
    local played="${BATS_TEST_TMPDIR}/played" \
          killed="${BATS_TEST_TMPDIR}/killed" \
          marker \
          tries=0

    # Safe with no sounds started.
    progress_sound_stop

    play_sound() { printf '%s\n' "${1}" > "${played}"; }
    progress_play_sound "short.mp3"
    marker="${_progress_sound_entries[0]#*:}"

    while (( tries < 40 )); do
        [[ -s "${played}" && ! -e "${marker}" ]] && break
        sleep 0.05
        tries=$(( tries + 1 ))
    done
    [ ! -e "${marker}" ]

    kill() { printf '%s\n' "$*" >> "${killed}"; }
    progress_sound_stop
    progress_sound_stop
    [ ! -e "${killed}" ]
    [ "${#_progress_sound_entries[@]}" -eq 0 ]
}

@test "progress_pin_start and progress_pin_stop: pins header with DECSTBM, captures logs, replays into scrollback, and removes temp file" {
    local start_out="${BATS_TEST_TMPDIR}/start.out" \
          step_out="${BATS_TEST_TMPDIR}/step.out" \
          stop_out="${BATS_TEST_TMPDIR}/stop.out" \
          log_file

    fake_terminal
    progress_terminal_size() { printf '30 100\n'; }
    TERM_PROGRAM="ghostty"

    progress_pin_start "${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt" \
        ".dotfiles Installer" "Install Mac software" \
        "${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt" 2> "${start_out}"

    [ "${_progress_top}" -gt 1 ]
    [ "${_progress_pin_eye_row}" -gt 1 ]
    [ "${_progress_pin_eye_col}" -gt 0 ]
    log_file="${_progress_pin_log}"
    [ -n "${log_file}" ]
    [ -f "${log_file}" ]

    # Emits synchronized header + DECSTBM scroll region + cursor placement below the header.
    [ "${LOG_TEE_FILE}" == "${log_file}" ]
    [[ "$(< "${start_out}")" == *"${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[r${LOG_ESCAPE}[2J${LOG_ESCAPE}[H"* ]]
    [[ "$(< "${start_out}")" == *".dotfiles Installer"* ]]
    [[ "$(< "${start_out}")" == *"Install Mac software"* ]]
    [[ "$(< "${start_out}")" == *"${LOG_ESCAPE}[${_progress_top};30r${LOG_ESCAPE}[${_progress_top};1H${LOG_ESCAPE}[?2026l" ]]

    # Logger appends to LOG_TEE_FILE while pinned.
    log_info "Brewing coffee for the installer" 2> /dev/null
    [[ "$(< "${log_file}")" == *"Brewing coffee for the installer"* ]]

    # progress_start and progress_stop preserve the pinned top margin instead of resetting to row 1.
    progress_animate() { _progress_pid="fake"; }
    progress_halt() { _progress_pid=""; }
    progress_start "Homebrew" 2> "${step_out}"
    [[ "$(< "${step_out}")" == *"${LOG_ESCAPE}[${_progress_top};29r"* ]]
    progress_stop 2> "${step_out}"
    [[ "$(< "${step_out}")" == *"${LOG_ESCAPE}[${_progress_top};30r"* ]]

    # progress_pin_stop restores full scrollback, replays header + captured log, clears LOG_TEE_FILE, and deletes the temp file.
    progress_pin_stop 2> "${stop_out}"
    [ "${_progress_top}" -eq 1 ]
    [ -z "${_progress_pin_log}" ]
    [ -z "${LOG_TEE_FILE}" ]
    [ "${_progress_pin_eye_row}" -eq 0 ]
    [ ! -e "${log_file}" ]
    [[ "$(< "${stop_out}")" == "${LOG_ESCAPE}[r${LOG_ESCAPE}[2J${LOG_ESCAPE}[H"* ]]
    [[ "$(< "${stop_out}")" == *".dotfiles Installer"* ]]
    [[ "$(< "${stop_out}")" == *"Brewing coffee for the installer"* ]]

    # Idempotent when called a second time.
    progress_pin_stop 2> "${stop_out}"
    [ ! -s "${stop_out}" ]
}

@test "_progress_draw_bar: updates pinned eye cells atomically only when the expression changes" {
    local out_plain \
          out_eye \
          out_same \
          last_eyes=""

    _progress_pin_eye_row=0
    _progress_pin_eye_col=0
    out_plain="$(_progress_draw_bar 30 "BAR" 0 2>&1)"
    [ "${out_plain}" == "${LOG_ESCAPE}7${LOG_ESCAPE}[30;1HBAR${LOG_ESCAPE}[K${LOG_ESCAPE}8" ]

    ANIMATION_SETTLED_EYE_STYLE="${LOG_ESCAPE}[38;2;255;155;106m"
    _progress_pin_eye_row=7
    _progress_pin_eye_col=42
    out_eye="$(_progress_draw_bar 30 "BAR" 0 2>&1)"
    [[ "${out_eye}" == "${LOG_ESCAPE}[?2026h${LOG_ESCAPE}7${LOG_ESCAPE}[30;1HBAR${LOG_ESCAPE}[K${LOG_ESCAPE}[7;42H"*"${LOG_ESCAPE}8${LOG_ESCAPE}[?2026l" ]]

    # Same tick expression as last_eyes skips the eye cursor jump.
    animation_eye_glyph 0
    last_eyes="${REPLY}"
    out_same="$(_progress_draw_bar 30 "BAR" 0 2>&1)"
    [ "${out_same}" == "${LOG_ESCAPE}7${LOG_ESCAPE}[30;1HBAR${LOG_ESCAPE}[K${LOG_ESCAPE}8" ]
}

@test "progress_pin_start: falls back cleanly when disabled, on Warp, on short terminals, or without a tty" {
    local cases=("disabled" "warp" "short" "notty") \
          out \
          case_name

    for case_name in "${cases[@]}"; do
        fake_terminal
        PROGRESS_PIN=1
        TERM_PROGRAM="ghostty"
        progress_terminal_size() { printf '30 80\n'; }

        case "${case_name}" in
            disabled) PROGRESS_PIN=0 ;;
            warp) TERM_PROGRAM="WarpTerminal" ;;
            short) progress_terminal_size() { printf '10 80\n'; } ;;
            notty) log_stderr_is_terminal() { return 1; } ;;
        esac

        out="$(progress_pin_start "${SMALL_LOGO}" "H" "S" "${SMALL_ANIMATION}" 2>&1)"
        [ -z "${out}" ]
        [ "${_progress_top}" -eq 1 ]
        [ -z "${_progress_pin_log}" ]
    done
}
