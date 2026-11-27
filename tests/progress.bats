#!/usr/bin/env bats
# Run: bats tests/progress.bats

setup() {
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/common.sh"
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/progress.sh"

    CAPTURE="${BATS_TEST_TMPDIR}/stderr"
    LOGO="${BATS_TEST_DIRNAME}/../assets/logo.txt"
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
        printf '\n  .dotfiles Installer\n  Install Mac software\n\n'
    } > "${BATS_TEST_TMPDIR}/expected"

    cmp "${CAPTURE}" "${BATS_TEST_TMPDIR}/expected"
}

@test "progress_banner: headline and subtitle remain when the logo is missing" {
    progress_banner "${BATS_TEST_TMPDIR}/missing.txt" ".dotfiles Installer" "Install Mac software" 2> "${CAPTURE}"

    printf '\n  .dotfiles Installer\n  Install Mac software\n\n' > "${BATS_TEST_TMPDIR}/expected"

    cmp "${CAPTURE}" "${BATS_TEST_TMPDIR}/expected"
}

@test "progress_banner: the first piece starts at the top, the last frame is the plain text below the headroom and a row lower" {
    # The canvas is the two rows of headroom, the two rows of the logo and the row of the line.
    local plain animated tail redraw="${LOG_ESCAPE}[?2026h${LOG_ESCAPE}[5A${LOG_ESCAPE}[J" \
          shown="${LOG_ESCAPE}[?2026l" \
          blank="${LOG_NEWLINE}"

    plain="$(progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}" 2>&1)"
    fake_terminal
    animated="$(progress_banner "${SMALL_LOGO}" ".dotfiles Installer" "Install Mac software" "${SMALL_ANIMATION}" 2>&1)"

    # Before the first move back to the top: the canvas with the part of the line that is there
    # from the start. After it, held until it is shown: the first frame, the first piece set in the
    # top row, at the fourth column of the terminal.
    [[ "${animated}" == "${blank}${blank}${blank}${blank}  ▀▀${LOG_NEWLINE}${redraw}"* ]]
    [[ "${animated#*"${redraw}"}" == "${LOG_ESCAPE}[4GB${LOG_NEWLINE}${blank}${blank}${blank}  ▀▀${LOG_NEWLINE}"* ]]
    # After the last one: the logo in the row the line left, so below the headroom and a blank row.
    tail="${animated##*"${redraw}"}"
    [ "${tail/"${shown}"/}" == "${blank}${blank}${blank}${plain}" ]
}

@test "progress_banner: the logo ends in the text color, the headline is bold" {
    local redraw="${LOG_ESCAPE}[5A${LOG_ESCAPE}[J" \
          blank="${LOG_NEWLINE}" \
          logo_style \
          title_style

    run env LOG_COLOR="always" TERM="xterm" "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/common.sh'
        source '${BATS_TEST_DIRNAME}/../scripts/progress.sh'
        log_stderr_is_terminal() { return 0; }
        progress_terminal_size() { printf '24 80\n'; }
        animation_wait() { :; }
        printf '%s\n%s\n' \"\${PROGRESS_SGR_TEXT}\" \"\${PROGRESS_SGR_TITLE}\"
        progress_banner '${SMALL_LOGO}' '.dotfiles Installer' 'Install Mac software' '${SMALL_ANIMATION}'
    "
    [ "${status}" -eq 0 ]
    logo_style="${lines[0]}"
    title_style="${lines[1]}"

    [[ "${title_style}" == "${LOG_ESCAPE}[${LOG_ATTRIBUTE_BOLD};"* ]]
    [[ "${output##*"${redraw}"}" == "${blank}${blank}${blank}  ${logo_style}A"* ]]
    [[ "${output}" == *"  ${title_style}.dotfiles Installer${LOG_ESCAPE}[0m"* ]]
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
    local redraw="${LOG_ESCAPE}[2A${LOG_ESCAPE}[J"

    progress_interactive() { return 0; }
    fake_terminal
    typed "DUn"

    run progress_confirm "Choose an action:" "Install .dotfiles" "Do nothing" < <(printf '%s' "${REPLY}")
    [ "${lines[3]}" == "${redraw}  y    Install .dotfiles (default)" ]
    [ "${lines[4]}" == "❯ n    Do nothing" ]
    [ "${lines[5]}" == "${redraw}❯ y    Install .dotfiles (default)" ]
    [ "${lines[6]}" == "  n    Do nothing" ]
    [ "${lines[7]}" == "${redraw}  y    Install .dotfiles (default)" ]
    [ "${lines[8]}" == "❯ n    Do nothing" ]
    [ "${#lines[@]}" -eq 9 ]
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
