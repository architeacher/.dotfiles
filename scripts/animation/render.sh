#!/usr/bin/env bash

# The frames: what rests, the pieces in the air over it, and how a frame reaches the terminal. Part
# of scripts/animation/animation.sh.

# Sets the constants of the frames, see animation_setup.
animation_render_init() {
    # A piece in slow motion fades in: in its first frames its cells show as these shades, one per
    # frame, in its color at a quarter, a half and three quarters of its brightness, the first one
    # faint as well.
    readonly ANIMATION_SHADES="░▒▓"
    # The SGR attribute of the faint shade.
    readonly ANIMATION_FAINT=2

    # For each style of ANIMATION_COLORS, the stages of a piece that fades in: one for each shade, at
    # color * <number of shades> + stage. Set by animation_set_fades, empty when colors are off.
    ANIMATION_FADES=()
}

# usage: animation_dim <style> <percent> [attribute]  (REPLY: the style, darker)
# A style in truecolor (38;2;R;G;B) or in 256 colors (38;5;N), with its color at that share of its
# brightness and the attribute in place of its own. In 256 colors each step of the color cube is
# scaled. Without colors the style is empty, and so is the result.
animation_dim() {
    local codes="${1#"${ANIMATION_ESCAPE}["}" \
          percent="${2}" \
          attribute="${3:-}" \
          cube \
          red \
          green \
          blue

    REPLY=""
    [[ -n "${1}" ]] || return 0

    # The color is at the end, after an attribute if the style has one.
    codes="${codes%m}"
    case "${codes}" in
        *"38;2;"*)
            IFS=';' read -r red green blue <<< "${codes##*38;2;}"
            codes="38;2;$(( red * percent / 100 ));$(( green * percent / 100 ));$(( blue * percent / 100 ))"
            ;;
        *"38;5;"*)
            # The steps of the cube, from 0 to 5 each, then scaled.
            cube=$(( ${codes##*38;5;} - 16 ))
            red=$(( cube / 36 ))
            green=$(( cube / 6 % 6 ))
            blue=$(( cube % 6 ))
            codes="38;5;$(( 16 + 36 * (red * percent / 100) + 6 * (green * percent / 100) + blue * percent / 100 ))"
            ;;
    esac

    REPLY="${ANIMATION_ESCAPE}[${attribute:+${attribute};}${codes}m"
}

# Makes ANIMATION_FADES from ANIMATION_COLORS. A client calls it after it sets the colors, and
# animation_setup for the colors it starts with.
animation_set_fades() {
    local shades="${#ANIMATION_SHADES}" \
          attribute \
          index \
          stage

    ANIMATION_FADES=()

    for (( index = 0; index < ${#ANIMATION_COLORS[@]}; index++ )); do
        # Darkest first: with three shades a quarter, a half and three quarters of the brightness.
        for (( stage = 0; stage < shades; stage++ )); do
            attribute=""
            (( stage > 0 )) || attribute="${ANIMATION_FAINT}"
            animation_dim "${ANIMATION_COLORS[index]}" "$(( (stage + 1) * 100 / (shades + 1) ))" "${attribute}"
            ANIMATION_FADES[index * shades + stage]="${REPLY}"
        done
    done
}

# usage: animation_frame <frame> <base> [style]  (frame in REPLY)
# The art is built like a game of falling blocks. The canvas is the headroom, the rows of the art
# and the row of the line. The pieces come one after the other: from its frame in ANIMATION_STARTS
# a piece goes through the poses of its path, falls a row per frame and rests from its frame in
# ANIMATION_RESTS on. The next one starts as it rests, or while it falls its last rows. The cells a
# piece has in the line are no part of the shape that moves: they show from the frame the piece
# starts from, so before it does, in its color, and the pieces complete the line.
# What rests is written as text. The pieces in the air are set over it, each run of a sprite at its
# own column: so a piece can be anywhere, also between or over what rests. Nothing of it is drawn
# outside the canvas. A piece in slow motion fades in, see ANIMATION_SHADES.
# <base> is what the art stands on: "bar" for the line, "flash" for the line in the text style, or
# "none": the line is gone and the art sits a row lower, in the row of the line, where it stays.
# A style replaces the colors of the cells.
# The steps below share the lines of this function: for each one what rests, where that ends, and
# the pieces in the air set over it.
animation_frame() {
    local frame="${1}" \
          base="${2}" \
          style="${3:-}" \
          height="${#ANIMATION_ART[@]}" \
          canvas="" \
          ends=() \
          lines=() \
          overs=() \
          line \
          moving

    for (( line = 0; line <= ANIMATION_HEADROOM + height; line++ )); do
        lines[line]=""
        overs[line]=""
        ends[line]=0
    done

    animation_rests "${frame}" "${base}" "${style}"

    # The pieces in the air: started before this frame, not at rest yet.
    for (( moving = 0; moving < ${#ANIMATION_RESTS[@]}; moving++ )); do
        (( ANIMATION_STARTS[moving] < frame && frame < ANIMATION_RESTS[moving] )) || continue

        animation_overlay "${moving}" "${frame}" "${style}"
    done

    for (( line = 0; line <= ANIMATION_HEADROOM + height; line++ )); do
        [[ -z "${lines[line]}" ]] || canvas+="${ANIMATION_INDENT}${lines[line]}${ANIMATION_RESET}"
        [[ -z "${overs[line]}" ]] || canvas+="${overs[line]}${ANIMATION_RESET}"
        canvas+="${ANIMATION_NEWLINE}"
    done

    REPLY="${canvas}"
}

# usage: animation_rests <frame> <base> <style>
# A step of animation_frame: what rests in that frame, as text in its lines, each run at its column
# in its color: what belongs to no piece, the pieces that rest by now, and the cells in the line of
# those that have started.
animation_rests() {
    local frame="${1}" \
          base="${2}" \
          style="${3}" \
          height="${#ANIMATION_ART[@]}" \
          lowered=0 \
          blanks \
          color \
          column \
          index \
          line \
          piece \
          row \
          text

    printf -v blanks '%*s' "${ANIMATION_WIDTH}" ""
    [[ "${base}" != "none" ]] || lowered=1

    for (( index = 0; index < ${#ANIMATION_RUNS[@]}; index++ )); do
        piece="${ANIMATION_RUN_PIECES[index]}"
        row="${ANIMATION_RUN_ROWS[index]}"
        # What belongs to no piece, the pieces that rest by now, and the cells in the line of those
        # that have started.
        (( piece < 0 )) || (( ANIMATION_RESTS[piece] <= frame )) ||
            (( row == height && ANIMATION_STARTS[piece] <= frame )) || continue
        # Without the line there is no run of it, and the art is a row lower.
        (( row < height || lowered == 0 )) || continue
        line=$(( ANIMATION_HEADROOM + row + lowered ))

        color="${style}"
        [[ -n "${color}" ]] || {
            color="${ANIMATION_STYLE_STATIC}"
            (( piece < 0 )) || color="${ANIMATION_COLORS[piece % ${#ANIMATION_COLORS[@]}]}"
            [[ "${base}" != "flash" ]] || (( row < height )) || color="${ANIMATION_STYLE_TEXT}"
        }

        # The runs come in the order of their columns: on every line a run is to the right of the
        # one before it.
        column="${ANIMATION_RUN_COLUMNS[index]}"
        text="${ANIMATION_RUNS[index]}"
        lines[line]+="${blanks:0:column - ends[line]}${color}${text}"
        ends[line]=$(( column + ${#text} ))
    done
}

# usage: animation_overlay <piece> <frame> <style>
# A step of animation_frame: the piece in the air in that frame, its sprite in its pose and its
# color, set over the lines, see animation_set_runs. A piece in slow motion fades in, see
# ANIMATION_SHADES.
animation_overlay() {
    local moving="${1}" \
          frame="${2}" \
          style="${3}" \
          shade="" \
          above \
          age \
          aside \
          color \
          pose \
          sprite \
          turns

    # Its pose in this frame, "<turns> <columns> <half rows>", cut apart without a subshell or a
    # here-string: Bash 3.2 writes a file for each of those.
    age=$(( frame - ANIMATION_STARTS[moving] - 1 ))
    pose="${ANIMATION_POSES[ANIMATION_FIRSTS[moving] + age]}"
    turns="${pose%% *}"
    pose="${pose#* }"
    aside="${pose%% *}"
    above="${pose#* }"
    # Between two rows, half a row above a row: one row higher, in the sprite half a row lower.
    # Bigger than its size, it has a sprite for this frame.
    sprite="${ANIMATION_SCALED[ANIMATION_FIRSTS[moving] + age]:-${ANIMATION_SPRITES[(moving * 8 + turns) * 2 + above % 2]:-}}"
    above=$(( (above + 1) / 2 ))
    color="${style:-${ANIMATION_COLORS[moving % ${#ANIMATION_COLORS[@]}]}}"

    # A piece that fades in: in its first frames each of its cells is a shade, the darkest first, in
    # its color made darker.
    (( ANIMATION_FADING[moving] == 0 || age >= ${#ANIMATION_SHADES} )) || {
        shade="${ANIMATION_SHADES:age:1}"
        color="${style:-${ANIMATION_FADES[(moving % ${#ANIMATION_COLORS[@]}) * ${#ANIMATION_SHADES} + age]}}"
    }

    animation_set_runs "${moving}" "${aside}" "${above}" "${color}" "${shade}" "${sprite}"
}

# usage: animation_set_runs <piece> <columns> <rows> <color> <shade> <sprite>
# A step of animation_overlay: each run of the sprite set over the lines at its own column, for the
# piece that many columns aside and rows above its place, in the color, each cell the shade if
# there is one. Nothing is drawn outside the canvas, see ANIMATION_REACH.
animation_set_runs() {
    local moving="${1}" \
          aside="${2}" \
          above="${3}" \
          color="${4}" \
          shade="${5}" \
          sprite="${6}" \
          height="${#ANIMATION_ART[@]}" \
          reach="${ANIMATION_REACH}" \
          column \
          line \
          text

    (( reach > ANIMATION_WIDTH )) || reach="${ANIMATION_WIDTH}"

    # The runs of the sprite, "<row>,<column>,<text> " one after the other.
    while [[ -n "${sprite}" ]]; do
        text="${sprite%% *}"
        sprite="${sprite#* }"
        line=$(( ANIMATION_HEADROOM + ANIMATION_TOPS[moving] - above + ${text%%,*} ))
        text="${text#*,}"
        column=$(( ANIMATION_LEFTS[moving] + aside + ${text%%,*} ))
        text="${text#*,}"

        # Only what is on the canvas: a text that reached past the screen would wrap.
        (( line >= 0 && line <= ANIMATION_HEADROOM + height && column < reach )) || continue
        (( column >= 0 )) || {
            text="${text:0 - column}"
            column=0
        }
        text="${text:0:reach - column}"
        [[ -n "${text}" ]] || continue
        # The reset keeps the faint shade from the run set after it.
        [[ -z "${shade}" ]] || text="${text//?/${shade}}${ANIMATION_RESET}"

        # Set at its column: the cursor moves there, the first column is 1.
        overs[line]+="${ANIMATION_ESCAPE}[$(( ${#ANIMATION_INDENT} + column + 1 ))G${color}${text}"
    done
}

# usage: animation_draw <milliseconds> <frame> <base> [style]
# Draws the frame over the one before it, on stderr, then waits. The frame sits between the two
# marks of synchronized output: a terminal that knows them shows the frame once it is complete, so
# no half drawn frame flickers. Any other terminal ignores them. The cursor rests below the canvas,
# so a script that is interrupted leaves a clean screen.
animation_draw() {
    local milliseconds="${1}"

    shift
    animation_frame "$@"
    # Hold the screen, back to the top of the canvas, erase to the end of the screen, draw, show.
    printf '%s[?2026h%s[%dA%s[J%s%s[?2026l' \
        "${ANIMATION_ESCAPE}" "${ANIMATION_ESCAPE}" "$(( ANIMATION_HEADROOM + ${#ANIMATION_ART[@]} + 1 ))" \
        "${ANIMATION_ESCAPE}" "${REPLY}" "${ANIMATION_ESCAPE}" >&2

    animation_wait "${milliseconds}"
}
