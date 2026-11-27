#!/usr/bin/env bash

# The frames: what rests, the pieces in the air over it, and how a frame reaches the terminal. Part
# of scripts/animation/animation.sh.

# Sets the constants of the frames, see animation_setup.
_animation_render_init() {
    # A piece that fades in (marked with ░ in the scene file): in its first frames its cells show as
    # these shades, one per frame, in its color at a quarter, a half and three quarters of its
    # brightness, the first one faint as well.
    readonly ANIMATION_SHADES="░▒▓"
    # The SGR attribute of the faint shade.
    readonly ANIMATION_FAINT=2

    # For each style of ANIMATION_COLORS, the stages of a piece that fades in: one for each shade, at
    # color * <number of shades> + stage. Set by animation_set_fades, empty when colors are off.
    ANIMATION_FADES=()
    # The art at twice its size with specify's shadow, a line of text for each row. Set by
    # _animation_shadow, empty at its own size.
    ANIMATION_SHADOWED=()
    # Precomputed doubled resting runs for ANIMATION_SCALE=2, two halves per run at index * 2 + half.
    ANIMATION_RUNS_DOUBLED=()
}

# usage: animation_canvas_height [scale] [height]  (REPLY: rows of the canvas)
# The headroom, the rows of the art and the row of the line, at that scale (defaults to
# ANIMATION_SCALE and the loaded art).
animation_canvas_height() {
    local scale="${1:-${ANIMATION_SCALE}}" \
          height="${2:-${#ANIMATION_ART[@]}}"

    REPLY=$(( (ANIMATION_HEADROOM + height + 1) * scale ))
}

# usage: _animation_double <text> <half>  (REPLY: that half of the text at twice its size)
# At twice its size a cell is two columns and two rows: half 0 is the upper row, 1 the lower one. A
# half block fills the row of its half and leaves the other one blank, any other character fills both.
_animation_double() {
    local text="${1}" \
          half="${2}" \
          char \
          index

    REPLY=""

    for (( index = 0; index < ${#text}; index++ )); do
        char="${text:index:1}"

        case "${char}" in
            "${ANIMATION_UPPER}")
                char=" "
                (( half != 0 )) || char="${ANIMATION_FULL}"
                ;;
            "${ANIMATION_LOWER}")
                char=" "
                (( half != 1 )) || char="${ANIMATION_FULL}"
                ;;
        esac

        REPLY+="${char}${char}"
    done
}

# Precomputes both halves of every resting run in ANIMATION_RUNS for ANIMATION_SCALE=2, at
# index * 2 + half in ANIMATION_RUNS_DOUBLED.
_animation_double_runs() {
    local index

    ANIMATION_RUNS_DOUBLED=()
    for (( index = 0; index < ${#ANIMATION_RUNS[@]}; index++ )); do
        _animation_double "${ANIMATION_RUNS[index]}" 0
        ANIMATION_RUNS_DOUBLED[index * 2]="${REPLY}"
        _animation_double "${ANIMATION_RUNS[index]}" 1
        ANIMATION_RUNS_DOUBLED[index * 2 + 1]="${REPLY}"
    done
}

# usage: _animation_outline <row>...
# The rows with specify's shadow, in ANIMATION_SHADOWED: the outline of their blocks moved half a cell
# right and half a cell down, drawn in double lines through the centers of the cells. At the center
# of a cell meet the moved cells of the one above it to the left, the one above it, the one to its
# left and its own; a line runs between two of them where one is a block and the other is not. A
# blank cell and a cell of the fill, the shade, show the line; where none runs the fill stays. The
# outline reaches a column past the rows. Below the last row it is cut off.
_animation_outline() {
    local shape=("$@") \
          padded=() \
          width=0 \
          blanks \
          char \
          column \
          corner \
          corners \
          line \
          row

    ANIMATION_SHADOWED=()

    for (( row = 0; row < ${#shape[@]}; row++ )); do
        (( ${#shape[row]} <= width )) || width="${#shape[row]}"
    done

    # A blank row above and a blank column to the left, each row a column longer than the widest
    # one: every cell has the cells above it and to its left.
    printf -v blanks '%*s' "$(( width + 2 ))" ""
    padded[0]="${blanks}"
    for (( row = 0; row < ${#shape[@]}; row++ )); do
        padded[row + 1]=" ${shape[row]}${blanks:${#shape[row]} + 1}"
    done

    for (( row = 0; row < ${#shape[@]}; row++ )); do
        line=""

        for (( column = 0; column <= width; column++ )); do
            char="${padded[row + 1]:column + 1:1}"
            if [[ "${char}" != " " && "${char}" != "${ANIMATION_SHADE}" ]]; then
                line+="${char}"
                continue
            fi

            # The cells above it to the left, above it and to its left, 1 for a block. Its own
            # is no block.
            corners=""
            for corner in "${padded[row]:column:1}" "${padded[row]:column + 1:1}" "${padded[row + 1]:column:1}"; do
                [[ "${corner}" == "${ANIMATION_FULL}" ]] && corners+=1 || corners+=0
            done

            case "${corners}" in
                001) char="╗" ;;
                010) char="╚" ;;
                011) char="╬" ;;
                100) char="╝" ;;
                101) char="║" ;;
                110) char="═" ;;
                111) char="╔" ;;
            esac
            line+="${char}"
        done

        # Without the blanks at its end.
        ANIMATION_SHADOWED[row]="${line%"${line##*[! ]}"}"
    done
}

# usage: _animation_shadow
# At twice its size the art gets specify's shadow once it is in place, see animation_play: its rows
# doubled, see _animation_double, with their outline, see _animation_outline. Nothing at its own size,
# where the halves of the blocks cannot hold lines that run through the centers of the cells.
_animation_shadow() {
    local doubled=() \
          row

    ANIMATION_SHADOWED=()
    (( ANIMATION_SCALE == 2 && ${#ANIMATION_ART[@]} > 0 )) || return 0

    for (( row = 0; row < ${#ANIMATION_ART[@]}; row++ )); do
        _animation_double "${ANIMATION_ART[row]}" 0
        doubled+=("${REPLY}")
        _animation_double "${ANIMATION_ART[row]}" 1
        doubled+=("${REPLY}")
    done

    _animation_outline "${doubled[@]}"
}

# usage: _animation_dim <style> <percent> [attribute]  (REPLY: the style, darker)
# A style in truecolor (38;2;R;G;B) or in 256 colors (38;5;N), with its color at that share of its
# brightness and the attribute in place of its own. In 256 colors the color cube (16-231) and
# grayscale ramp (232-255) are scaled; standard palette colors (0-15) keep their index. Without
# colors the style is empty, and so is the result.
_animation_dim() {
    local codes="${1#"${ANIMATION_ESCAPE}["}" \
          percent="${2}" \
          attribute="${3:-}"

    REPLY=""
    [[ -n "${1}" ]] || return 0

    codes="${codes%m}"
    case "${codes}" in
        *"38;2;"*) _animation_dim_rgb "${codes##*38;2;}" "${percent}" && codes="${REPLY}" ;;
        *"38;5;"*) _animation_dim_256 "${codes##*38;5;}" "${percent}" && codes="${REPLY}" ;;
    esac

    REPLY="${ANIMATION_ESCAPE}[${attribute:+${attribute};}${codes}m"
}

# usage: _animation_dim_rgb <R;G;B[;...]> <percent>  (REPLY: scaled 38;2;R;G;B)
_animation_dim_rgb() {
    local tail="${1}" \
          percent="${2}" \
          red \
          green \
          blue

    red="${tail%%;*}"
    tail="${tail#*;}"
    green="${tail%%;*}"
    tail="${tail#*;}"
    blue="${tail%%;*}"
    [[ "${red}" =~ ^[0-9]+$ && "${green}" =~ ^[0-9]+$ && "${blue}" =~ ^[0-9]+$ ]] || return 1

    REPLY="38;2;$(( red * percent / 100 ));$(( green * percent / 100 ));$(( blue * percent / 100 ))"
}

# usage: _animation_dim_256 <N[;...]> <percent>  (REPLY: scaled 38;5;N)
_animation_dim_256() {
    local color="${1%%;*}" \
          percent="${2}" \
          cube \
          red \
          green \
          blue

    [[ "${color}" =~ ^[0-9]+$ ]] || return 1
    if (( color < 16 || color > 255 )); then
        REPLY="38;5;${color}"
        return 0
    fi
    if (( color >= 232 )); then
        REPLY="38;5;$(( 232 + (color - 232) * percent / 100 ))"
        return 0
    fi

    # The steps of the cube, from 0 to 5 each, then scaled.
    cube=$(( color - 16 ))
    red=$(( cube / 36 ))
    green=$(( cube / 6 % 6 ))
    blue=$(( cube % 6 ))
    REPLY="38;5;$(( 16 + 36 * (red * percent / 100) + 6 * (green * percent / 100) + blue * percent / 100 ))"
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
            _animation_dim "${ANIMATION_COLORS[index]}" "$(( (stage + 1) * 100 / (shades + 1) ))" "${attribute}"
            ANIMATION_FADES[index * shades + stage]="${REPLY}"
        done
    done
}

# usage: animation_frame <frame> <base> [style]  (frame in REPLY)
# The art is built like a game of falling blocks. The canvas is the headroom, the rows of the art
# and the row of the line. The pieces come one after the other: from its frame in ANIMATION_STARTS
# a piece goes through the poses of its path, falls under gravity (see animation_fall) and rests
# from its frame in ANIMATION_RESTS on. The next one starts as it rests, or earlier with an explicit
# start time. The cells a piece has in the line are no part of the shape that moves: they show from
# the frame the piece starts from, so before it does, in its color, and the pieces complete the line.
# What rests is written as text. The pieces in the air are set over it, each run of a sprite at its
# own column: so a piece can be anywhere, also between or over what rests. Nothing of it is drawn
# outside the canvas. A piece that fades in shows through ANIMATION_SHADES.
# <base> is what the art stands on: "bar" for the line, "flash" for the line in the text style, or
# "none": the line is gone and the art sits a row lower, in the row of the line, where it stays.
# "final" is "none" with the art as it ends: a color of the pieces for each row in turn, as specify
# colors its banner, and at twice its size specify's shadow, see _animation_shadow.
# A style replaces the colors of the cells.
# At twice its size, see ANIMATION_SCALE, each row of the canvas is two lines and each cell two
# columns, see _animation_double. The pieces move in the cells and half rows of the art, so a frame
# at twice its size is the same frame, only bigger.
# The steps below share the lines of this function: for each one what rests, where that ends, and
# the pieces in the air set over it.
animation_frame() {
    local frame="${1}" \
          base="${2}" \
          style="${3:-}" \
          canvas="" \
          ends=() \
          lines=() \
          overs=() \
          line \
          moving \
          rows

    animation_canvas_height
    rows="${REPLY}"

    for (( line = 0; line < rows; line++ )); do
        lines[line]=""
        overs[line]=""
        ends[line]=0
    done

    if [[ "${base}" == "final" ]]; then
        _animation_rests_final "${style}"
    else
        _animation_rests "${frame}" "${base}" "${style}"
    fi

    # The pieces in the air: started before this frame, not at rest yet.
    for (( moving = 0; moving < ${#ANIMATION_RESTS[@]}; moving++ )); do
        (( ANIMATION_STARTS[moving] < frame && frame < ANIMATION_RESTS[moving] )) || continue

        _animation_overlay "${moving}" "${frame}" "${style}"
    done

    for (( line = 0; line < rows; line++ )); do
        [[ -z "${lines[line]}" ]] || canvas+="${ANIMATION_INDENT}${lines[line]}${ANIMATION_RESET}"
        [[ -z "${overs[line]}" ]] || canvas+="${overs[line]}${ANIMATION_RESET}"
        canvas+="${ANIMATION_NEWLINE}"
    done

    REPLY="${canvas}"
}

# usage: _animation_rests <frame> <base> <style>
# A step of animation_frame: what rests in that frame, as text in its lines, each run at its column
# in its color: what belongs to no piece, the pieces that rest by now, and the cells in the line of
# those that have started.
_animation_rests() {
    local frame="${1}" \
          base="${2}" \
          style="${3}" \
          colors="${#ANIMATION_COLORS[@]}" \
          height="${#ANIMATION_ART[@]}" \
          lowered=0 \
          at \
          blanks \
          color \
          column \
          half \
          index \
          line \
          part \
          piece \
          row \
          text

    printf -v blanks '%*s' "$(( ANIMATION_WIDTH * ANIMATION_SCALE ))" ""
    [[ "${base}" != "none" ]] || lowered=1

    (( ANIMATION_SCALE != 2 || ${#ANIMATION_RUNS_DOUBLED[@]} == ${#ANIMATION_RUNS[@]} * 2 )) || _animation_double_runs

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

        color=""
        (( piece < 0 )) && color="${ANIMATION_STYLE_STATIC}"
        (( piece < 0 || colors == 0 )) || color="${ANIMATION_COLORS[piece % colors]}"
        [[ "${base}" != "flash" ]] || (( row < height )) || color="${ANIMATION_STYLE_TEXT}"
        color="${style:-${color}}"

        # The runs come in the order of their columns: on every line a run is to the right of the
        # one before it.
        column="${ANIMATION_RUN_COLUMNS[index]}"
        text="${ANIMATION_RUNS[index]}"

        if (( ANIMATION_SCALE == 1 )); then
            lines[line]+="${blanks:0:column - ends[line]}${color}${text}"
            ends[line]=$(( column + ${#text} ))
            continue
        fi

        # At twice its size a run takes two precomputed lines, see _animation_double_runs.
        for half in 0 1; do
            part="${ANIMATION_RUNS_DOUBLED[index * 2 + half]}"
            at=$(( line * 2 + half ))
            lines[at]+="${blanks:0:column * 2 - ends[at]}${color}${part}"
            ends[at]=$(( column * 2 + ${#part} ))
        done
    done
}

# usage: _animation_rests_final <style>
# A step of animation_frame for base "final": each non-blank row in a style of ANIMATION_ROW_STYLES
# (or ANIMATION_COLORS) in turn, lowered into the row of the line, at twice its size with specify's
# shadow (see _animation_shadow).
_animation_rests_final() {
    local style="${1}" \
          colors="${#ANIMATION_COLORS[@]}" \
          height="${#ANIMATION_ART[@]}" \
          shown=0 \
          color \
          row \
          text

    for (( row = 0; row < height * ANIMATION_SCALE; row++ )); do
        text="${ANIMATION_ART[row]:-}"
        (( ${#ANIMATION_SHADOWED[@]} == 0 )) || text="${ANIMATION_SHADOWED[row]:-}"
        [[ -n "${text// /}" ]] || continue

        color=""
        (( colors == 0 )) || color="${ANIMATION_COLORS[shown % colors]}"
        (( ${#ANIMATION_ROW_STYLES[@]} == 0 )) || color="${ANIMATION_ROW_STYLES[shown % ${#ANIMATION_ROW_STYLES[@]}]}"
        color="${style:-${color}}"
        lines[(ANIMATION_HEADROOM + 1) * ANIMATION_SCALE + row]="${color}${text}"
        shown=$(( shown + 1 ))
    done
}

# usage: _animation_overlay <piece> <frame> <style>
# A step of animation_frame: the piece in the air in that frame, each run of its sprite in its pose
# and color set over overs at its own column. A piece that fades in shows through ANIMATION_SHADES.
# Nothing is drawn outside the canvas, see ANIMATION_REACH.
_animation_overlay() {
    local moving="${1}" \
          frame="${2}" \
          style="${3}" \
          colors="${#ANIMATION_COLORS[@]}" \
          height="${#ANIMATION_ART[@]}" \
          reach="${ANIMATION_REACH}" \
          shade="" \
          above \
          age \
          aside \
          color \
          column \
          half \
          line \
          part \
          pose \
          sprite \
          text \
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
    sprite="${ANIMATION_SCALED[ANIMATION_FIRSTS[moving] + age]:-${ANIMATION_SPRITES[moving * ANIMATION_SPRITE_STRIDE + turns * ANIMATION_PHASES + above % 2]:-}}"
    above=$(( (above + 1) / 2 ))

    color=""
    (( colors == 0 )) || color="${ANIMATION_COLORS[moving % colors]}"
    color="${style:-${color}}"

    # A piece that fades in: in its first frames each of its cells is a shade, the darkest first, in
    # its color made darker.
    (( ANIMATION_FADING[moving] == 0 || age >= ${#ANIMATION_SHADES} )) || {
        shade="${ANIMATION_SHADES:age:1}"
        color=""
        (( colors == 0 )) || color="${ANIMATION_FADES[(moving % colors) * ${#ANIMATION_SHADES} + age]:-}"
        color="${style:-${color}}"
    }

    (( reach > ANIMATION_WIDTH )) || reach="${ANIMATION_WIDTH}"

    # The runs of the sprite, "<row>,<column>,<text>" separated by spaces.
    while [[ -n "${sprite}" ]]; do
        text="${sprite%% *}"
        sprite="${sprite#"${text}"}"
        sprite="${sprite# }"
        [[ -n "${text}" ]] || continue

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
        [[ -z "${shade}" ]] || text="${text//?/${shade}}"

        if (( ANIMATION_SCALE == 1 )); then
            part="${text}"
            # The reset keeps the faint shade from the run set after it.
            [[ -z "${shade}" ]] || part+="${ANIMATION_RESET}"
            # Set at its column: the cursor moves there, the first column is 1.
            overs[line]+="${ANIMATION_ESCAPE}[$(( ${#ANIMATION_INDENT} + column + 1 ))G${color}${part}"
            continue
        fi

        # At twice its size a run takes two lines, see _animation_double.
        for half in 0 1; do
            _animation_double "${text}" "${half}"
            part="${REPLY}"
            [[ -z "${shade}" ]] || part+="${ANIMATION_RESET}"
            overs[line * 2 + half]+="${ANIMATION_ESCAPE}[$(( ${#ANIMATION_INDENT} + column * 2 + 1 ))G${color}${part}"
        done
    done
}

# usage: _animation_draw <milliseconds> <frame> <base> [style]
# Draws the frame over the one before it, on stderr, then waits. The frame sits between the two
# marks of synchronized output: a terminal that knows them shows the frame once it is complete, so
# no half drawn frame flickers. Any other terminal ignores them. The cursor rests below the canvas,
# so a script that is interrupted leaves a clean screen.
_animation_draw() {
    local milliseconds="${1}" \
          canvas

    shift
    animation_frame "$@"
    canvas="${REPLY}"
    animation_canvas_height
    # Hold the screen, back to the top of the canvas, erase to the end of the screen, draw, show.
    printf '%s[?2026h%s[%dA%s[J%s%s[?2026l' \
        "${ANIMATION_ESCAPE}" "${ANIMATION_ESCAPE}" "${REPLY}" \
        "${ANIMATION_ESCAPE}" "${canvas}" "${ANIMATION_ESCAPE}" >&2

    animation_wait "${milliseconds}"
}
