#!/usr/bin/env bash

# The scene: the art, the pieces it is cut into, where each one belongs and how it comes. Part of
# scripts/animation/animation.sh.

# Sets the names of the pieces and an empty scene, see animation_setup.
_animation_scene_init() {
    # The names a piece can have in the scene file: the letters, as the columns of a spreadsheet.
    # The pieces come in the order of this list.
    readonly ANIMATION_NAMES="ABCDEFGHIJKLMNOPQRSTUVWXYZ"

    _animation_reset
}

# Empties the scene, which animation_load sets: the rows of the art and the length of the longest
# one, and the columns the canvas reaches: as many, or more where a piece that starts bigger reaches
# past them.
# Then its runs, the line under the art counted as one row more. A run is what one piece has side
# by side in one row: its text, its row, its column and the number of its piece, -1 for what belongs
# to no piece and is there from the start. The runs are in the order of their columns.
# Then its pieces, in the order they come. The row of the top of each and the column of its left
# edge. The frame it starts from, its first step is in the frame after, and the frame it rests
# from. In slow motion, the most times as long it makes a frame, else 0. 1 when it fades in, else
# 0. The scale it starts at, in thousandths: 1000 is its own size. What it does once it lands, one
# after the other: the half rows of a bounce, > and < for a roll along the floor a column to the
# right or the left, a dot for a frame it waits there, 0 for nothing. 1 when it moves in whole rows
# only, else 0: a piece with a shade or with other characters than the blocks, whose cells cannot be
# split in halves.
# The poses of all pieces in one list, "<turns> <columns> <half rows>" for each frame a piece is in
# the air, and where the poses of each piece begin in it.
# Then the sprites, the shape of piece p after t eighth turns at
# p * ANIMATION_SPRITE_STRIDE + t * ANIMATION_PHASES, and half a row lower at the place after it:
# its runs, each as "<row>,<column>,<text>" from its top left corner. A piece that is bigger than
# its size has a sprite of its own in each such frame, at the place of its pose in ANIMATION_POSES.
# Also clears cached render state (ANIMATION_SHADOWED, ANIMATION_RUNS_DOUBLED).
_animation_reset() {
    ANIMATION_ART=()
    ANIMATION_WIDTH=0
    ANIMATION_REACH=0
    ANIMATION_RUNS=()
    ANIMATION_RUNS_DOUBLED=()
    ANIMATION_RUN_ROWS=()
    ANIMATION_RUN_COLUMNS=()
    ANIMATION_RUN_PIECES=()
    ANIMATION_TOPS=()
    ANIMATION_LEFTS=()
    ANIMATION_STARTS=()
    ANIMATION_RESTS=()
    ANIMATION_SLOWS=()
    ANIMATION_FADING=()
    ANIMATION_SCALES=()
    ANIMATION_LANDINGS=()
    ANIMATION_EYES=()
    ANIMATION_WHOLE=()
    ANIMATION_POSES=()
    ANIMATION_FIRSTS=()
    ANIMATION_SPRITES=()
    ANIMATION_SCALED=()
    ANIMATION_SHADOWED=()
    ANIMATION_SETTLED_ROWS=0
    ANIMATION_SETTLED_LEADING=0
    ANIMATION_SETTLED_EYE_UP=0
    ANIMATION_SETTLED_EYE_COL=0
    ANIMATION_SETTLED_EYE_STYLE=""
}

# usage: _animation_halves <text>  (REPLY: "<halves> <rest of the text>")
# The number at the start of the text in halves: ½ and .5 are a half, so 2, 1½, 1.5 and ½ are 4, 3,
# 3 and 1. No number is 0.
_animation_halves() {
    local text="${1}" \
          number \
          whole

    number="${text%%[!0-9.]*}"
    text="${text#"${number}"}"
    whole="${number%%.*}"
    REPLY=$(( 10#${whole:-0} * 2 ))
    [[ "${number}" != *.5 ]] || REPLY=$(( REPLY + 1 ))
    [[ "${text}" != "½"* ]] || {
        REPLY=$(( REPLY + 1 ))
        text="${text#½}"
    }

    REPLY="${REPLY} ${text}"
}

# usage: _animation_parse <line>  (REPLY: "<steps>|<start>|<slow>|<fade>|<scale>|<landings>|<eyes>|<skipped>")
# Reads what follows the name of a piece in the scene file, blanks taken out. It is written in the
# order things happen:
#   @<seconds>  shows up then                ←  →  a column to the left, to the right
#   ~<times>    comes in slow motion         ↑  ↓  a row up, down
#   ░           fades in                     ⟳  ⟲  a quarter turn clockwise, counter-clockwise
#                                            ⟳½ ⟲½ an eighth turn: a + turns into an ×
#   ⤢<times>    starts that much bigger      ↖ ↗ ↘ ↙  a column and a row at once, up or down
#   ◉           eyes and wink when settled   [ ]   the moves in it at once, in one frame: [↙⟲]
#   ⇅<rows>     bounces when it lands        ·     waits a frame: at the top, or on the floor
#                                                  after a ⇅, ↷ or ↶
#                                            ↷  ↶  rolls a column to the right, to the left, on
#                                                  the floor once it lands
# A number after a move, a roll, a wait or a bracket repeats it: ←2, ⟳4, ↶3, ·2, [←↓]2. The rows of
# a bounce and the times of a scale are ½, 1, 1½ or 1.5, and so on. The times of a slow motion are a
# whole number: how many times as long a frame gets at most, ~2, ANIMATION_SLOWEST without a number.
# The steps come back as _animation_path takes them, a character each: < > ^ v r l and the dot, and
# the steps of a frame that has more than one in parentheses: (<v). An r or an l is an eighth turn,
# so a quarter turn is two in one frame: (rr). The start in frames, empty without @. The slow motion
# in times, 0 without ~. The scale in thousandths, 1000 without ⤢. What it does once it lands, see
# ANIMATION_LANDINGS, 0 for nothing. 1 when it gets eyes and winks at scale 2, else 0. Anything else
# is skipped, and comes back last, so that a check can name it.
# One part at a time, see _animation_parse_effect, _animation_parse_landing, _animation_parse_joined
# and _animation_parse_move: each takes what it reads off the text and notes it in the locals here.
_animation_parse() {
    local text="${1}" \
          steps="" \
          start="" \
          slow=0 \
          fade=0 \
          scale=1000 \
          landings="" \
          eyes=0 \
          skipped=""

    while [[ -n "${text}" ]]; do
        _animation_parse_effect || _animation_parse_landing || _animation_parse_joined || _animation_parse_move || {
            skipped+="${text:0:1}"
            text="${text:1}"
        }
    done

    landings="${landings% }"
    REPLY="${steps}|${start}|${slow}|${fade}|${scale}|${landings:-0}|${eyes}|${skipped}"
}

# A step of _animation_parse: the effect its text starts with, taken off the text and noted in its
# start, slow, fade, scale or eyes. False when the text starts with something else. The icons are
# cut off as text, not as characters: so it works in any locale.
_animation_parse_effect() {
    local number

    case "${text}" in
        "@"*)
            _animation_take_seconds "${text#@}"
            number="${REPLY%%|*}"
            text="${REPLY#*|}"
            _animation_frames "${number}"
            start="${REPLY}"
            ;;
        "~"*)
            text="${text#"~"}"
            number="${text%%[!0-9]*}"
            text="${text#"${number}"}"
            slow=$(( 10#${number:-${ANIMATION_SLOWEST}} ))
            ;;
        "░"*)
            fade=1
            text="${text#░}"
            ;;
        "⤢"*)
            _animation_halves "${text#⤢}"
            scale=$(( ${REPLY%% *} * 500 ))
            text="${REPLY#* }"
            # No number: its own size.
            (( scale > 0 )) || scale=1000
            ;;
        "◉"*)
            eyes=1
            text="${text#◉}"
            ;;
        *)
            return 1
            ;;
    esac
}

# usage: _animation_take_seconds <text>  (REPLY: "<seconds>|<rest of text>")
# Takes a leading decimal number (with at most one ".digits" fraction) off <text>.
_animation_take_seconds() {
    local text="${1}" \
          number \
          fraction

    number="${text%%[!0-9]*}"
    text="${text#"${number}"}"
    if [[ "${text}" == "."[0-9]* ]]; then
        fraction="${text#.}"
        fraction="${fraction%%[!0-9]*}"
        number+=".${fraction}"
        text="${text#".${fraction}"}"
    fi

    REPLY="${number}|${text}"
}

# A step of _animation_parse: what the piece does once it lands, its text starts with, taken off the
# text and added to its landings: a bounce, ⇅ and its rows, as the half rows, a roll, ↷ or ↶, as >
# or <, a wait on the floor, a · after one of those, as a dot, each as many times as the number after
# it says. False when the text starts with something else, also for a · before the piece lands: that
# one waits at the top, see _animation_parse_move.
_animation_parse_landing() {
    local step

    case "${text}" in
        "⇅"*)
            _animation_halves "${text#⇅}"
            landings+="${REPLY%% *} "
            text="${REPLY#* }"

            return 0
            ;;
        "↷"*) step=">" text="${text#↷}" ;;
        "↶"*) step="<" text="${text#↶}" ;;
        "·"*)
            [[ -n "${landings}" ]] || return 1
            step="." text="${text#·}"
            ;;
        *) return 1 ;;
    esac

    _animation_repeat "${text}" "${step} "
    landings+="${REPLY%%|*}"
    text="${REPLY#*|}"
}

# A step of _animation_parse: moves in brackets, [←↓⟲], taken off the text and added to its steps as
# one frame, in parentheses, as many times as the number after the bracket says. A wait in it is no
# move, and anything but a move is skipped. False when the text starts with something else, or has
# no closing bracket.
_animation_parse_joined() {
    local inner

    [[ "${text}" == "["*"]"* ]] || return 1
    inner="${text#"["}"
    inner="${inner%%"]"*}"
    text="${text#*"]"}"

    _animation_parse_inner "${inner}"
    skipped+="${REPLY#*|}"
    # One frame: the parentheses of a diagonal in it and its waits go.
    inner="${REPLY%%|*}"
    inner="${inner//[().]/}"
    (( ${#inner} < 2 )) || inner="(${inner})"

    _animation_repeat "${text}" "${inner}"
    steps+="${REPLY%%|*}"
    text="${REPLY#*|}"
}

# usage: _animation_parse_inner <text>  (REPLY: "<steps>|<skipped>")
# A step of _animation_parse_joined: the text in the brackets, read as moves. What is no move comes
# back after "|".
_animation_parse_inner() {
    local text="${1}" \
          steps="" \
          bad=""

    while [[ -n "${text}" ]]; do
        _animation_parse_move || {
            bad+="${text:0:1}"
            text="${text:1}"
        }
    done

    REPLY="${steps}|${bad}"
}

# A step of _animation_parse (and _animation_parse_inner): the move its text starts with, taken off
# the text and added to its steps, as many times as the number after it says. A diagonal is a column
# and a row in the same frame, a quarter turn two eighths. False when the text starts with something
# else.
_animation_parse_move() {
    local step

    # The eighths before the quarters: ⟳½ starts with ⟳.
    case "${text}" in
        "⟳½"*) step="r" text="${text#⟳½}" ;;
        "⟲½"*) step="l" text="${text#⟲½}" ;;
        "←"*) step="<" text="${text#←}" ;;
        "→"*) step=">" text="${text#→}" ;;
        "↑"*) step="^" text="${text#↑}" ;;
        "↓"*) step="v" text="${text#↓}" ;;
        "↖"*) step="(<^)" text="${text#↖}" ;;
        "↗"*) step="(>^)" text="${text#↗}" ;;
        "↘"*) step="(>v)" text="${text#↘}" ;;
        "↙"*) step="(<v)" text="${text#↙}" ;;
        "⟳"*) step="(rr)" text="${text#⟳}" ;;
        "⟲"*) step="(ll)" text="${text#⟲}" ;;
        "·"*) step="." text="${text#·}" ;;
        *) return 1 ;;
    esac

    _animation_repeat "${text}" "${step}"
    steps+="${REPLY%%|*}"
    text="${REPLY#*|}"
}

# usage: _animation_repeat <text> <token>  (REPLY: "<repeated>|<rest of text>")
# Takes a leading repeat count off <text> (once without a number) and repeats <token> that many
# times. <token> never contains "|".
_animation_repeat() {
    local text="${1}" \
          token="${2}" \
          count \
          repeated=""

    count="${text%%[!0-9]*}"
    text="${text#"${count}"}"
    count=$(( 10#${count:-1} ))

    while (( count > 0 )); do
        repeated+="${token}"
        count=$(( count - 1 ))
    done

    REPLY="${repeated}|${text}"
}

# usage: animation_load <art file> [scene file]
# Reads the art and how it is animated, see _animation_reset. The scene file starts with the pieces:
# a row for each row of the art and one more for the line under it. Each letter names the piece that
# the cell at its place belongs to, see ANIMATION_NAMES. A cell under a blank or under any other
# mark belongs to no piece and is there from the start, as every cell is without the file. After
# these rows comes a line for each piece that does more than fall straight down: its name, then what
# it does, see _animation_parse. A "#" starts a comment.
# What is not a readable file leaves no rows: an animation is decoration and must not stop a script.
# The steps below share the lists of this function, as Bash lets a function see the locals of the
# one that calls it: the rows of cells and of names, the map as it is written, the name and the line
# of each piece that has one, the names in use, and the moves and the start of each piece.
animation_load() {
    local file="${1:?file required}" \
          animation="${2:-}" \
          cells=() \
          marks=() \
          movers=() \
          lines=() \
          moves=() \
          times=() \
          map="" \
          used=""

    _animation_reset
    _animation_read_art "${file}" || return 0
    _animation_read_scene "${animation}"
    _animation_name_pieces
    _animation_read_moves
    _animation_pad_rows
    _animation_cut_runs
    _animation_make_sprites
    _animation_schedule
}

# usage: _animation_read_art <file>
# A step of animation_load: the rows of the art and the longest one. False when the file cannot be
# read.
_animation_read_art() {
    local file="${1}" \
          row

    [[ -f "${file}" && -r "${file}" ]] || return 1

    while IFS= read -r row || [[ -n "${row}" ]]; do
        ANIMATION_ART+=("${row}")
        (( ${#row} <= ANIMATION_WIDTH )) || ANIMATION_WIDTH="${#row}"
    done < "${file}"

    ANIMATION_REACH="${ANIMATION_WIDTH}"
}

# usage: _animation_read_scene <file>
# A step of animation_load: the rows of names, a row for each row of the art and one more for the
# line, in marks, and as they are written in map. Then the line of each piece that has one: its name
# in movers, what it does in lines, blanks taken out. Nothing without a readable file.
_animation_read_scene() {
    local file="${1}" \
          height="${#ANIMATION_ART[@]}" \
          name \
          row

    [[ -f "${file}" && -r "${file}" ]] || return 0

    while IFS= read -r row || [[ -n "${row}" ]]; do
        # The rows of the pieces first. What is not a name stands for no piece, like a blank.
        (( ${#marks[@]} > height )) || {
            marks+=("${row//[!${ANIMATION_NAMES}]/ }")
            map+="${row}"

            continue
        }

        # Then a line for a piece: it starts with its name. The blanks after it are for the eye.
        row="${row%%#*}"
        name="${row%%[[:space:]]*}"
        row="${row#"${name}"}"
        [[ -z "${name}" ]] || {
            movers+=("${name}")
            lines+=("${row//[[:space:]]/}")
        }
    done < "${file}"
}

# A step of animation_load: the names in use, in used, in the order the pieces fall: the place of a
# name is the number of its piece. Until the steps after this one say more, each piece has its top in
# the line, its left edge past the art, and just falls.
_animation_name_pieces() {
    local height="${#ANIMATION_ART[@]}" \
          index \
          name

    for (( index = 0; index < ${#ANIMATION_NAMES}; index++ )); do
        name="${ANIMATION_NAMES:index:1}"
        [[ "${map}" != *"${name}"* ]] || {
            ANIMATION_TOPS[${#used}]="${height}"
            ANIMATION_LEFTS[${#used}]="${ANIMATION_WIDTH}"
            ANIMATION_SLOWS[${#used}]=0
            ANIMATION_FADING[${#used}]=0
            ANIMATION_SCALES[${#used}]=1000
            ANIMATION_LANDINGS[${#used}]=0
            ANIMATION_EYES[${#used}]=0
            ANIMATION_WHOLE[${#used}]=0
            used+="${name}"
        }
    done
}

# A step of animation_load: what each piece with a line does, see _animation_parse, at the number of
# the piece: its moves in moves, its start in times.
_animation_read_moves() {
    local eyes \
          fade \
          index \
          landings \
          name \
          piece \
          scale \
          slow \
          start \
          steps

    for (( index = 0; index < ${#movers[@]}; index++ )); do
        name="${movers[index]}"
        [[ "${#name}" -eq 1 && "${used}" == *"${name}"* ]] || continue

        piece="${used%%"${name}"*}"
        piece="${#piece}"
        _animation_parse "${lines[index]}"
        IFS='|' read -r steps start slow fade scale landings eyes _ <<< "${REPLY}"
        moves[piece]="${steps}"
        times[piece]="${start}"
        ANIMATION_SLOWS[piece]="${slow}"
        ANIMATION_FADING[piece]="${fade}"
        ANIMATION_SCALES[piece]="${scale}"
        ANIMATION_LANDINGS[piece]="${landings}"
        ANIMATION_EYES[piece]="${eyes}"
    done
}

# A step of animation_load: the rows of cells, the rows of the art and then the line, and the
# rows of names, each as long as the art is wide, so that every cell has a character and a name, or
# a blank.
_animation_pad_rows() {
    local height="${#ANIMATION_ART[@]}" \
          art \
          blanks \
          names \
          row

    printf -v blanks '%*s' "${ANIMATION_WIDTH}" ""

    for (( row = 0; row <= height; row++ )); do
        art="${ANIMATION_ART[row]:-}"
        cells[row]="${art}${blanks:${#art}}"
        names="${marks[row]:-}"
        marks[row]="${names}${blanks:${#names}}"
    done

    cells[height]="${blanks// /${ANIMATION_UPPER}}"
}

# A step of animation_load: the runs, see _animation_reset, column after column, so that they are in
# the order of their columns. A run starts at a cell that is not blank and not of the piece of the
# cell before it, see _animation_add_run.
_animation_cut_runs() {
    local height="${#ANIMATION_ART[@]}" \
          art \
          column \
          end \
          name \
          names \
          row

    for (( column = 0; column < ANIMATION_WIDTH; column++ )); do
        for (( row = 0; row <= height; row++ )); do
            art="${cells[row]}"
            names="${marks[row]}"
            name="${names:column:1}"

            [[ "${art:column:1}" != " " ]] || continue
            (( column == 0 )) || [[ "${art:column - 1:1}" == " " || "${names:column - 1:1}" != "${name}" ]] || continue

            end="${column}"
            while (( end < ANIMATION_WIDTH )) && [[ "${art:end:1}" != " " && "${names:end:1}" == "${name}" ]]; do
                end=$(( end + 1 ))
            done

            _animation_add_run "${row}" "${column}" "${art:column:end - column}" "${name}" "${used}"
        done
    done
}

# usage: _animation_add_run <row> <column> <text> <name> <used>
# A step of _animation_cut_runs: a run of the piece of that name, or of no piece for a blank name.
# The shape of a piece is what it has in the art, its cells in the line are no part of it: a run in
# the art moves the top and the left edge of its piece, and one of other characters than the blocks
# makes it move in whole rows only.
_animation_add_run() {
    local row="${1}" \
          column="${2}" \
          run="${3}" \
          name="${4}" \
          used="${5}" \
          piece \
          text

    ANIMATION_RUNS+=("${run}")
    ANIMATION_RUN_ROWS+=("${row}")
    ANIMATION_RUN_COLUMNS+=("${column}")

    if [[ "${name}" == " " ]]; then
        ANIMATION_RUN_PIECES+=(-1)
        return 0
    fi

    # As many names are before it in the order as its number is.
    piece="${used%%"${name}"*}"
    piece="${#piece}"
    ANIMATION_RUN_PIECES+=("${piece}")

    (( row < ${#ANIMATION_ART[@]} )) || return 0
    (( ANIMATION_TOPS[piece] <= row )) || ANIMATION_TOPS[piece]="${row}"
    (( ANIMATION_LEFTS[piece] <= column )) || ANIMATION_LEFTS[piece]="${column}"
    # One block at a time: Bash 3.2 matches a bracket of multibyte characters by byte.
    text="${run//${ANIMATION_FULL}/}"
    text="${text//${ANIMATION_UPPER}/}"
    text="${text//${ANIMATION_LOWER}/}"
    [[ -z "${text}" ]] || ANIMATION_WHOLE[piece]=1
}

# A step of animation_load: the sprite of each piece as it stands, its runs from its top left
# corner, see _animation_reset.
_animation_make_sprites() {
    local height="${#ANIMATION_ART[@]}" \
          column \
          index \
          piece \
          row

    for (( index = 0; index < ${#ANIMATION_RUNS[@]}; index++ )); do
        piece="${ANIMATION_RUN_PIECES[index]}"
        row="${ANIMATION_RUN_ROWS[index]}"
        (( piece >= 0 && row < height )) || continue

        row=$(( row - ANIMATION_TOPS[piece] ))
        column=$(( ANIMATION_RUN_COLUMNS[index] - ANIMATION_LEFTS[piece] ))
        ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE]+="${row},${column},${ANIMATION_RUNS[index]} "
    done
}

# A step of animation_load: the path of each piece, see _animation_path, and the frames it starts
# and rests from. A piece starts at its start time. Without one, the first piece starts with the
# animation and each one after it as the one ahead of it comes to rest.
_animation_schedule() {
    local frame \
          piece

    for (( piece = 0; piece < ${#used}; piece++ )); do
        _animation_path "${piece}" "${moves[piece]:-}"
        frame="${times[piece]:-}"
        [[ -n "${frame}" ]] || {
            frame=0
            (( piece == 0 )) || frame="${ANIMATION_RESTS[piece - 1]}"
        }
        ANIMATION_STARTS+=("${frame}")
        ANIMATION_RESTS+=("$(( frame + REPLY ))")
    done
}
