#!/usr/bin/env bash

# The shapes of the pieces: how a piece looks after it turns. Part of
# scripts/animation/animation.sh.

# usage: _animation_sprite <piece> <turns> [phase] [scale]  (REPLY: the sprite)
# Makes the sprite of the piece after that many eighth turns to the right, see ANIMATION_SPRITES.
# With phase 1 it is half a row lower. A cell of the block characters is two squares, one above the
# other: the squares are turned and moved, then read back as cells. An odd eighth tilts the squares
# first, see _animation_tilt, and the quarter turns turn what it tilted. A piece of other characters
# has no other side: its sprite is the one that stands upright. A piece with a shade can turn, but
# not move half a row, see ANIMATION_WHOLE.
# A scale other than 1000, in thousandths, makes each square a block of squares: the sprite is that
# much bigger, centered over the columns of the piece, its bottom where the bottom of the piece is.
# Such a sprite is for one frame, see ANIMATION_SCALED: it only goes to REPLY.
# The steps below share the lists of this function: the squares, where the top one is, the size
# before and after the turn, the grid the squares are set in, where it is drawn, and the sprite.
_animation_sprite() {
    local piece="${1}" \
          turns="${2}" \
          phase="${3:-0}" \
          scale="${4:-1000}" \
          grid=() \
          inks=() \
          xs=() \
          ys=() \
          sprite="" \
          columns \
          high \
          left \
          lift \
          rows \
          scaled_columns \
          scaled_rows \
          shift \
          top \
          wide

    if _animation_squares "${piece}"; then
        (( turns % 2 == 0 )) || _animation_tilt
        _animation_bounds "${turns}"
        _animation_scaled_size "${phase}" "${scale}"
        _animation_grid "${turns}"
        _animation_cells
    else
        sprite="${ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE]:-}"
    fi

    REPLY="${sprite}"
    (( scale != 1000 )) || ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE + turns * ANIMATION_PHASES + phase]="${sprite}"
}

# usage: _animation_squares <piece>
# A step of _animation_sprite: the squares of the piece as it stands, in ys the row counted in
# halves of a cell, in xs the column, in inks what fills it, see _animation_inks. False for an empty
# piece or a piece of other characters than the blocks and the shade.
_animation_squares() {
    local piece="${1}" \
          parts=() \
          column \
          index \
          lower \
          part \
          row \
          text \
          upper

    IFS=' ' read -r -a parts <<< "${ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE]:-}"

    for (( part = 0; part < ${#parts[@]}; part++ )); do
        text="${parts[part]}"
        row="${text%%,*}"
        text="${text#*,}"
        column="${text%%,*}"
        text="${text#*,}"

        for (( index = 0; index < ${#text}; index++ )); do
            _animation_inks "${text:index:1}" || return 1

            [[ -z "${upper}" ]] || {
                ys+=("$(( row * 2 ))")
                xs+=("$(( column + index ))")
                inks+=("${upper}")
            }
            [[ -z "${lower}" ]] || {
                ys+=("$(( row * 2 + 1 ))")
                xs+=("$(( column + index ))")
                inks+=("${lower}")
            }
        done
    done

    (( ${#ys[@]} > 0 ))
}

# usage: _animation_inks <character>
# A step of _animation_squares: what fills the two squares of a cell, in upper and lower: solid,
# shade or nothing. False for a character that is not a block or the shade.
_animation_inks() {
    case "${1}" in
        "${ANIMATION_FULL}")
            upper="solid"
            lower="solid"
            ;;
        "${ANIMATION_UPPER}")
            upper="solid"
            lower=""
            ;;
        "${ANIMATION_LOWER}")
            upper=""
            lower="solid"
            ;;
        "${ANIMATION_SHADE}")
            upper="shade"
            lower="shade"
            ;;
        *)
            return 1
            ;;
    esac
}

# usage: _animation_bounds <turns>
# A step of _animation_sprite: the top square, the height and the width of the squares, and the rows
# and columns they take after the turns: a quarter turn makes the height the width. The squares
# start at the left edge. The top one can be the lower half of a cell: a turned piece starts at its
# first square. One that is not turned keeps the half, or moving it half a row lower would only take
# that half away.
_animation_bounds() {
    local turns="${1}" \
          bottom=0 \
          right=0 \
          index

    top=1
    (( turns != 0 )) || top=0
    for (( index = 0; index < ${#ys[@]}; index++ )); do
        (( ys[index] >= top )) || top="${ys[index]}"
        (( ys[index] <= bottom )) || bottom="${ys[index]}"
        (( xs[index] <= right )) || right="${xs[index]}"
    done

    high=$(( bottom - top + 1 ))
    wide=$(( right + 1 ))
    rows="${wide}"
    columns="${high}"
    (( turns / 2 % 2 == 1 )) || {
        rows="${high}"
        columns="${wide}"
    }
}

# usage: _animation_scaled_size <phase> <scale>
# A step of _animation_sprite: the rows and columns of squares the piece is drawn at, at least one
# each way. Its bottom stays at the bottom of the piece, half a row lower in phase 1: shift is the
# half rows from the top of the piece down to its own top, below zero when it is bigger. The whole
# rows of them go to lift and move its runs, a half that is left stays in shift and moves the
# squares. left: as many columns more on its left as on its right, the odd one on the right.
_animation_scaled_size() {
    local phase="${1}" \
          scale="${2}"

    scaled_rows=$(( (rows * scale + 500) / 1000 ))
    scaled_columns=$(( (columns * scale + 500) / 1000 ))
    (( scaled_rows > 0 )) || scaled_rows=1
    (( scaled_columns > 0 )) || scaled_columns=1

    shift=$(( rows - scaled_rows + phase ))
    lift=$(( shift / 2 ))
    (( shift >= lift * 2 )) || lift=$(( lift - 1 ))
    shift=$(( shift - lift * 2 ))
    left=$(( (columns - scaled_columns) / 2 ))
}

# usage: _animation_grid <turns>
# A step of _animation_sprite: each square turned, see _animation_turn, and set in the grid, rows of
# squares, columns wide, at the scale a block of squares, see _animation_scaled_size.
_animation_grid() {
    local turns="${1}" \
          across \
          column \
          down \
          index \
          row

    for (( index = 0; index < ${#ys[@]}; index++ )); do
        _animation_turn "${turns}" "$(( ys[index] - top ))" "${xs[index]}" "${high}" "${wide}"

        # The block of the square, from where it starts to where the next one does, a half row
        # lower when the shift says so.
        for (( down = row * scaled_rows / rows; down < (row + 1) * scaled_rows / rows; down++ )); do
            for (( across = column * scaled_columns / columns; across < (column + 1) * scaled_columns / columns; across++ )); do
                grid[(down + shift) * scaled_columns + across]="${inks[index]}"
            done
        done
    done

    rows=$(( scaled_rows + shift ))
    columns="${scaled_columns}"
}

# usage: _animation_turn <turns> <y> <x> <high> <wide>
# A step of _animation_grid: sets row and column in its caller after the quarter turns in the
# eighths. The eighth that is left has tilted it already, see _animation_tilt.
_animation_turn() {
    local turns="${1}" \
          y="${2}" \
          x="${3}" \
          high="${4}" \
          wide="${5}"

    case "$(( turns / 2 ))" in
        0)
            row="${y}"
            column="${x}"
            ;;
        1)
            row="${x}"
            column=$(( high - 1 - y ))
            ;;
        2)
            row=$(( high - 1 - y ))
            column=$(( wide - 1 - x ))
            ;;
        *)
            row=$(( wide - 1 - x ))
            column="${y}"
            ;;
    esac
}

# A step of _animation_sprite for an odd number of eighth turns: each square an eighth turn to the
# right about the middle of the piece, see _animation_tilt_square. Then the squares start at the
# left edge again, and in the top row of cells, its upper or its lower half.
_animation_tilt() {
    local top="${ys[0]}" \
          bottom="${ys[0]}" \
          right=0 \
          highest \
          index \
          leftmost \
          middle_x \
          middle_y

    for (( index = 0; index < ${#ys[@]}; index++ )); do
        (( ys[index] >= top )) || top="${ys[index]}"
        (( ys[index] <= bottom )) || bottom="${ys[index]}"
        (( xs[index] <= right )) || right="${xs[index]}"
    done
    # The middle, in thousandths of a square: halfway between the first and the last half row, and
    # between the first and the last column.
    middle_y=$(( (top + bottom) * 500 ))
    middle_x=$(( right * 500 ))

    for (( index = 0; index < ${#ys[@]}; index++ )); do
        _animation_tilt_square "$(( ys[index] * 1000 - middle_y ))" \
            "$(( xs[index] * 1000 - middle_x ))" "${middle_y}" "${middle_x}"
        ys[index]="${REPLY% *}"
        xs[index]="${REPLY#* }"
    done

    highest="${ys[0]}"
    leftmost="${xs[0]}"
    for (( index = 0; index < ${#ys[@]}; index++ )); do
        (( ys[index] >= highest )) || highest="${ys[index]}"
        (( xs[index] >= leftmost )) || leftmost="${xs[index]}"
    done
    # Whole rows of cells up or down, so that an upper half stays one.
    highest=$(( highest - (highest % 2 + 2) % 2 ))
    for (( index = 0; index < ${#ys[@]}; index++ )); do
        ys[index]=$(( ys[index] - highest ))
        xs[index]=$(( xs[index] - leftmost ))
    done
}

# usage: _animation_tilt_square <y> <x> <middle y> <middle x>  (REPLY: "<half row> <column>")
# A step of _animation_tilt: the square y half rows below and x columns to the right of the middle
# of the piece, in thousandths, an eighth turn to the right about that middle. Where it lands: its
# half row and its column, counted from the top left corner as the middle is, rounded to the
# nearest square. Rows count downwards: an eighth turn to the right takes a square right of the
# middle down and to the right, and one above it up and to the right.
_animation_tilt_square() {
    local y="${1}" \
          x="${2}" \
          middle_y="${3}" \
          middle_x="${4}" \
          cosine=707 \
          row

    # The cosine and the sine of an eighth turn are the same, in thousandths: a square right of the
    # middle goes as far down as it stays right.
    _animation_round "$(( (x + y) * cosine / 1000 + middle_y ))"
    row="${REPLY}"
    _animation_round "$(( (x - y) * cosine / 1000 + middle_x ))"
    REPLY="${row} ${REPLY}"
}

# usage: _animation_round <thousandths>  (REPLY: the nearest whole number)
# Halves away from zero, below zero as above it: the division of Bash cuts toward zero.
_animation_round() {
    REPLY=$(( (${1} + 500) / 1000 ))
    (( ${1} >= 0 )) || REPLY=$(( -((500 - ${1}) / 1000) ))
}

# A step of _animation_sprite: the grid read back as cells, see _animation_cell, and their runs in
# sprite as "<row>,<column>,<text>", lift rows and left columns from the top left corner of the
# piece. One column more than there are ends the last run.
_animation_cells() {
    local column \
          part \
          row \
          start \
          text

    for (( row = 0; row * 2 < rows; row++ )); do
        text=""

        for (( column = 0; column <= columns; column++ )); do
            _animation_cell "${row}" "${column}"
            part="${REPLY}"

            if [[ -n "${part}" ]]; then
                [[ -n "${text}" ]] || start="${column}"
                text+="${part}"
            elif [[ -n "${text}" ]]; then
                sprite+="$(( row + lift )),$(( start + left )),${text} "
                text=""
            fi
        done
    done
}

# usage: _animation_cell <row> <column>  (REPLY: the character of that cell, empty for a blank)
# A step of _animation_cells: the two squares of the cell in the grid, two rows of squares to a row
# of cells, read back as a block or the shade. Past the last column it is blank.
_animation_cell() {
    local row="${1}" \
          column="${2}" \
          upper="" \
          lower=""

    (( column == columns )) || {
        upper="${grid[row * 2 * columns + column]:-}"
        lower="${grid[(row * 2 + 1) * columns + column]:-}"
    }

    case "${upper}/${lower}" in
        solid/solid) REPLY="${ANIMATION_FULL}" ;;
        solid/*) REPLY="${ANIMATION_UPPER}" ;;
        */solid) REPLY="${ANIMATION_LOWER}" ;;
        /) REPLY="" ;;
        *) REPLY="${ANIMATION_SHADE}" ;;
    esac
}

# usage: _animation_scaled <piece> <turns> <columns> <half rows> <scale>
# For the last pose in ANIMATION_POSES: the sprite of the piece at that scale, in thousandths, see
# ANIMATION_SCALED. Nothing at 1000, where the sprites of its turns serve. The canvas reaches as far
# to the right as the sprite does, see ANIMATION_REACH.
_animation_scaled() {
    local piece="${1}" \
          turns="${2}" \
          aside="${3}" \
          above="${4}" \
          scale="${5}" \
          column \
          end \
          run \
          sprite

    (( scale != 1000 )) || return 0

    _animation_sprite "${piece}" "${turns}" "$(( above % 2 ))" "${scale}"
    sprite="${REPLY}"
    ANIMATION_SCALED[${#ANIMATION_POSES[@]} - 1]="${sprite}"

    # Its runs, "<row>,<column>,<text>": where each one ends.
    while [[ -n "${sprite}" ]]; do
        run="${sprite%% *}"
        sprite="${sprite#"${run}"}"
        sprite="${sprite# }"
        [[ -n "${run}" ]] || continue

        run="${run#*,}"
        column="${run%%,*}"
        run="${run#*,}"
        end=$(( ANIMATION_LEFTS[piece] + aside + column + ${#run} ))
        (( end <= ANIMATION_REACH )) || ANIMATION_REACH="${end}"
    done
}
