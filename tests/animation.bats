#!/usr/bin/env bats
# Run: bats tests/animation.bats

setup() {
    # The path is built at run time.
    # shellcheck disable=SC1091
    source "${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh"

    LOGO="${BATS_TEST_DIRNAME}/../assets/logo/logo.txt"
    # A logo of two rows and its animation: three pieces without moves. They fall in the order of
    # their names: A is the B, B is the column of the As, C is the column of the Cs. The line under
    # the logo is there under A and B from the start, C brings the rest of it.
    SMALL_LOGO="${BATS_TEST_TMPDIR}/small.txt"
    SMALL_ANIMATION="${BATS_TEST_TMPDIR}/small-animation.txt"
    printf 'A  C\nAB C\n' > "${SMALL_LOGO}"
    printf 'B  C\nBA C\n==CC\n' > "${SMALL_ANIMATION}"
    # The frames do not wait.
    sleep() { :; }
    # A fall of two or three rows then takes a frame per row, as the frames below are counted.
    ANIMATION_GRAVITY=750
    # The canvas starts behind an indent of 2, as the banner draws it.
    ANIMATION_INDENT="  "
}

# usage: flatten <frame>  (REPLY: the frame of the logo as a terminal shows it, colors off)
# A text that is set at a column, as the piece in the air is, takes the place of what is there.
flatten() {
    local frame="${1%"${ANIMATION_NEWLINE}"}" \
          column \
          line \
          rest \
          shown \
          text

    REPLY=""

    while IFS= read -r line; do
        shown="${line%%"${ANIMATION_ESCAPE}["*}"
        rest="${line#"${shown}"}"

        while [[ -n "${rest}" ]]; do
            rest="${rest#"${ANIMATION_ESCAPE}["}"
            column="${rest%%G*}"
            rest="${rest#*G}"
            text="${rest%%"${ANIMATION_ESCAPE}["*}"
            rest="${rest#"${text}"}"

            while (( ${#shown} < column - 1 )); do
                shown+=" "
            done
            shown="${shown:0:column - 1}${text}${shown:column - 1 + ${#text}}"
        done

        REPLY+="${shown}${ANIMATION_NEWLINE}"
    done <<< "${frame}"
}

# usage: check_animation <logo file> <animation file> [touches]
# Draws every frame until the last piece rests. False, with the frame and the names of the pieces
# in the air, when a frame shows fewer cells than there are: a cell that is missing is under another
# one, or outside the columns of the logo. Touches: how many frames may hide a cell, none without.
check_animation() {
    local animation="${2}" \
          touches="${3:-0}" \
          parts=() \
          names="" \
          rows="" \
          expected \
          frame \
          index \
          landed \
          moving \
          piece \
          pieces \
          row \
          shown \
          text \
          above \
          aside \
          rest \
          turns

    animation_load "${1}" "${animation}"
    # A piece that starts bigger is drawn in front of the others on purpose: each one is counted at
    # its own size, in the columns of the logo.
    ANIMATION_SCALED=()
    ANIMATION_REACH=0
    pieces="${#ANIMATION_RESTS[@]}"
    # The frame the last piece to land rests from: start times need not follow the letters.
    landed=0
    for (( rest = 0; rest < pieces; rest++ )); do
        (( ANIMATION_RESTS[rest] <= landed )) || landed="${ANIMATION_RESTS[rest]}"
    done

    # The names of the pieces in the order of their numbers, to say which one it is.
    for (( index = 0; index <= ${#ANIMATION_ART[@]}; index++ )); do
        IFS= read -r row
        rows+="${row}"
    done < "${animation}"
    for (( index = 0; index < ${#ANIMATION_NAMES}; index++ )); do
        [[ "${rows}" != *"${ANIMATION_NAMES:index:1}"* ]] || names+="${ANIMATION_NAMES:index:1}"
    done

    for (( frame = 1; frame <= landed; frame++ )); do
        # The cells that have to show: of all that rests, of each piece in the air in its pose, and
        # in the line of those that have started.
        expected=0
        for (( index = 0; index < ${#ANIMATION_RUNS[@]}; index++ )); do
            piece="${ANIMATION_RUN_PIECES[index]}"
            row="${ANIMATION_RUN_ROWS[index]}"
            (( piece < 0 )) || (( ANIMATION_RESTS[piece] <= frame )) ||
                (( row == ${#ANIMATION_ART[@]} && ANIMATION_STARTS[piece] <= frame )) || continue
            expected=$(( expected + ${#ANIMATION_RUNS[index]} ))
        done

        moving=""
        for (( piece = 0; piece < pieces; piece++ )); do
            (( ANIMATION_STARTS[piece] < frame && frame < ANIMATION_RESTS[piece] )) || continue

            moving+="${names:piece:1}"
            IFS=' ' read -r turns aside above <<< "${ANIMATION_POSES[ANIMATION_FIRSTS[piece] + frame - ANIMATION_STARTS[piece] - 1]}"
            IFS=' ' read -r -a parts <<< "${ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE + turns * ANIMATION_PHASES + above % 2]}"
            for (( index = 0; index < ${#parts[@]}; index++ )); do
                text="${parts[index]##*,}"
                expected=$(( expected + ${#text} ))
            done
        done

        animation_frame "${frame}" bar
        flatten "${REPLY}"
        shown="${REPLY//[[:space:]]/}"

        (( ${#shown} == expected )) && continue
        (( touches == 0 )) || {
            touches=$(( touches - 1 ))

            continue
        }

        echo "frame ${frame}, in the air ${moving}: ${#shown} cells show, ${expected} are there"

        return 1
    done
}

@test "animation_load: reads the rows unchanged, and the longest length" {
    animation_load "${LOGO}"

    [ "${#ANIMATION_ART[@]}" -eq 7 ]
    [ "${ANIMATION_WIDTH}" -eq 58 ]
    [ "$(printf '%s\n' "${ANIMATION_ART[@]}")" == "$(< "${LOGO}")" ]
}

@test "animation_load: no rows from what is not a readable file" {
    local cases=(
        "${BATS_TEST_TMPDIR}/missing.txt"
        "${BATS_TEST_TMPDIR}"
    ) \
    file

    for file in "${cases[@]}"; do
        ANIMATION_ART=("stale")
        ANIMATION_WIDTH=5
        ANIMATION_RUNS=("stale")
        ANIMATION_RUNS_DOUBLED=("stale")
        ANIMATION_STARTS=(0)
        ANIMATION_RESTS=(3)
        ANIMATION_SLOWS=(1)
        ANIMATION_WHOLE=(1)
        ANIMATION_POSES=("stale")
        ANIMATION_SPRITES=("stale")
        ANIMATION_SHADOWED=("stale")

        animation_load "${file}" "${SMALL_ANIMATION}"

        [ "${#ANIMATION_ART[@]}" -eq 0 ] || { echo "${file}: rows kept"; return 1; }
        [ "${ANIMATION_WIDTH}" -eq 0 ]
        [ "${#ANIMATION_RUNS[@]}" -eq 0 ]
        [ "${#ANIMATION_RUNS_DOUBLED[@]}" -eq 0 ]
        [ "${#ANIMATION_STARTS[@]}" -eq 0 ]
        [ "${#ANIMATION_RESTS[@]}" -eq 0 ]
        [ "${#ANIMATION_SLOWS[@]}" -eq 0 ]
        [ "${#ANIMATION_WHOLE[@]}" -eq 0 ]
        [ "${#ANIMATION_POSES[@]}" -eq 0 ]
        [ "${#ANIMATION_SPRITES[@]}" -eq 0 ]
        [ "${#ANIMATION_SHADOWED[@]}" -eq 0 ]
    done
}

@test "animation_load: cuts the logo and its line into the runs of the pieces, column after column" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # Piece 0 is A, piece 1 is B, piece 2 is C. -1: what is under a mark that is no name.
    [ "${ANIMATION_RUNS[*]}" == "A A ▀▀ B ▀▀ C C" ]
    [ "${ANIMATION_RUN_ROWS[*]}" == "0 1 2 1 2 0 1" ]
    [ "${ANIMATION_RUN_COLUMNS[*]}" == "0 0 0 1 2 3 3" ]
    [ "${ANIMATION_RUN_PIECES[*]}" == "1 1 -1 0 2 2 2" ]
}

@test "animation_load: a piece without moves falls from the top of the headroom, the next one starts when it rests" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # Two rows of headroom. A has its top in row 1: it starts three rows above its place and rests
    # from frame 4 on. B and C have theirs in row 0: three frames each.
    [ "${ANIMATION_HEADROOM}" -eq 2 ]
    [ "${ANIMATION_TOPS[*]}" == "1 0 0" ]
    [ "${ANIMATION_LEFTS[*]}" == "1 0 3" ]
    [ "${ANIMATION_FIRSTS[*]}" == "0 3 5" ]
    [ "${ANIMATION_STARTS[*]}" == "0 4 7" ]
    [ "${ANIMATION_RESTS[*]}" == "4 7 10" ]
}

@test "animation_load: the sprite of a piece is its runs in the logo, from its top left corner" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # At sixteen times the number of the piece: A is the B, B the two As, C the two Cs. The line is
    # no part of a sprite.
    [ "${ANIMATION_SPRITES[0]}" == "0,0,B " ]
    [ "${ANIMATION_SPRITES[16]}" == "0,0,A 1,0,A " ]
    [ "${ANIMATION_SPRITES[32]}" == "0,0,C 1,0,C " ]
}

@test "animation_load: the lines after the pieces are the moves, a # starts a comment" {
    # Moves for C only. Not a piece: X. Not a name: AB, and a line that starts with a blank.
    printf '%s\n' \
        'B  C' 'BA C' '==CC' \
        '' \
        '# The moves.' \
        'C → → ⟲   # from the left' \
        'X ←2' \
        'AB ←' \
        ' B →' > "${SMALL_ANIMATION}"

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # C starts two columns to the left, a quarter turn to the right of upright, two rows above its
    # place. Three steps, then two rows to fall: five air poses, resting at frame 13.
    [ "${ANIMATION_POSES[*]:ANIMATION_FIRSTS[2]}" == "2 -2 4 2 -1 4 2 0 4 0 0 4 0 0 2" ]
    [ "${ANIMATION_RESTS[*]}" == "4 7 13" ]
    [ "${ANIMATION_SLOWS[*]}" == "0 0 0" ]
}

@test "animation_frame: with a start time a piece can fall onto the one under it with a row between them" {
    # B starts in frame 2 and shows up at the top in frame 3, as A, the lower A, is a row above its
    # place. Then A rests.
    local cases=(
        "3|  A,,  A,,  ▀"
        "4|,  A,,  A,  ▀"
        "5|,,  A,  A,  ▀"
    ) \
    entry frame expected

    printf 'A\nA\n' > "${SMALL_LOGO}"
    printf 'B\nA\n=\nB @0.06\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "animation_load: ~, ░ and ⇅ are no moves: slow motion, the fade and the bounce, each on its own" {
    printf 'B  C\nBA C\n==CC\nC ~ →2\nB ░ ⇅1\n' > "${SMALL_ANIMATION}"

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # B falls straight down, C comes from two columns to the left: as they would without the icons.
    # A bounce of a row is two half rows: B lands, rises a row and hangs there, three frames more.
    # C's slow motion makes the frames up to four times as long, as a ~ without a number does.
    [ "${ANIMATION_SLOWS[*]}" == "0 0 ${ANIMATION_SLOWEST}" ]
    [ "${ANIMATION_FADING[*]}" == "0 1 0" ]
    [ "${ANIMATION_LANDINGS[*]}" == "0 2 0" ]
    [ "${ANIMATION_POSES[*]:ANIMATION_FIRSTS[2]}" == "0 -2 4 0 -1 4 0 0 4 0 0 2" ]
    [ "${ANIMATION_RESTS[*]}" == "4 10 15" ]
}

@test "_animation_parse: icons in the order things happen, a number repeats a move" {
    # <line, blanks taken out>|<steps>|<start in frames>|<slow motion in times>|<fade>|<scale in
    # thousandths>|<once it lands: the half rows of each bounce, > and < for each roll, a dot for
    # each wait>|<eyes>|<skipped>. A frame is 30 ms: 0.72 s is frame 24, 1 s is frame 33. A ~
    # without a number slows down four times. Bounces, rolls and waits on the floor come in the
    # order they are written; a wait before the first of them is at the top. Anything else is
    # skipped and comes back last: a full stop is no wait.
    local cases=(
        "↷⇅2↷⇅1↶2|||0|0|1000|> 4 > 2 < <|0|"
        "←⇅½↶|<||0|0|1000|1 <|0|"
        "↶·↶|||0|0|1000|< . <|0|"
        "↷·2↶|||0|0|1000|> . . <|0|"
        "·↶|.||0|0|1000|<|0|"
        "⇅½↶.↶.↶|||0|0|1000|1 < < <|0|.."
        "|||0|0|1000|0|0|"
        "←2|<<||0|0|1000|0|0|"
        "→⟳→|>(rr)>||0|0|1000|0|0|"
        "↑↓⟲·3|^v(ll)...||0|0|1000|0|0|"
        "⟳½⟲½2|rll||0|0|1000|0|0|"
        "@0.72~░←2⟳←⇅½|<<(rr)<|24|4|1|1000|1|0|"
        "@2.01~2░←3⇅½|<<<|67|2|1|1000|1|0|"
        "@1⇅1||33|0|0|1000|2|0|"
        "⇅½|||0|0|1000|1|0|"
        "⇅1½|||0|0|1000|3|0|"
        "⇅1.5|||0|0|1000|3|0|"
        "⇅2|||0|0|1000|4|0|"
        "⇅2⇅1⇅½|||0|0|1000|4 2 1|0|"
        "⤢2|||0|0|2000|0|0|"
        "⤢1½⇅1|||0|0|1500|2|0|"
        "⤢|||0|0|1000|0|0|"
        "~|||4|0|1000|0|0|"
        "~2|||2|0|1000|0|0|"
        "↙|(<v)||0|0|1000|0|0|"
        "↗2|(>^)(>^)||0|0|1000|0|0|"
        "[←↓⟲]|(<vll)||0|0|1000|0|0|"
        "[↙⟲]2|(<vll)(<vll)||0|0|1000|0|0|"
        "[←⟲½]2|(<l)(<l)||0|0|1000|0|0|"
        "[←]|<||0|0|1000|0|0|"
        "[·]|||0|0|1000|0|0|"
        "[←⇅]|<||0|0|1000|0|0|⇅"
        "[←|<||0|0|1000|0|0|["
        "░|||0|1|1000|0|0|"
        "◉|||0|0|1000|0|1|"
        "@0.00⤢2◉↷⇅2||0|0|0|2000|> 4|1|"
        "x←?|<||0|0|1000|0|0|x?"
        "@1.2.3||40|0|0|1000|0|0|.3"
    ) \
    entry line expected

    for entry in "${cases[@]}"; do
        line="${entry%%|*}"
        expected="${entry#*|}"

        _animation_parse "${line}"

        [ "${REPLY}" == "${expected}" ] || { echo "'${line}': ${REPLY}"; return 1; }
    done
}

@test "_animation_halves: the number at the start in halves, then the rest" {
    # <text>|<halves> <rest>
    local cases=(
        "|0 "
        "2|4 "
        "½|1 "
        "1½←|3 ←"
        "1.5⇅|3 ⇅"
        "10x|20 x"
    ) \
    entry text expected

    for entry in "${cases[@]}"; do
        text="${entry%%|*}"
        expected="${entry#*|}"

        _animation_halves "${text}"

        [ "${REPLY}" == "${expected}" ] || { echo "'${text}': '${REPLY}'"; return 1; }
    done
}

@test "animation_fall: faster in each frame, above its place until it lands" {
    # <gravity>|<half rows>|<whole>|<a height for each frame, in half rows>
    # With 750 a fall of two or three rows takes a frame per row. In whole rows a height is even.
    local cases=(
        "500|0|0|"
        "500|2|0|2 1"
        "500|4|0|4 3 1"
        "500|8|0|8 7 5 3 1"
        "500|10|0|10 9 7 5 3"
        "500|8|1|8 8 6 4 2"
        "750|4|0|4 2"
        "750|6|0|6 4 2"
    ) \
    entry gravity height whole heights

    for entry in "${cases[@]}"; do
        IFS='|' read -r gravity height whole heights <<< "${entry}"
        ANIMATION_GRAVITY="${gravity}"

        animation_fall "${height}" "${whole}"

        [ "${REPLY}" == "${heights}" ] || { echo "${height} at ${gravity}, whole ${whole}: ${REPLY}"; return 1; }
    done
}

@test "animation_bounce: the landing, the fall played backwards, then the fall" {
    # <half rows>|<whole>|<a height for each frame, in half rows>
    # In whole rows a half is dropped.
    local cases=(
        "0|0|"
        "1|0|0 1 1"
        "2|0|0 1 2 2 1"
        "4|0|0 1 3 4 4 3 1"
        "1|1|"
        "2|1|0 2 2 2 2"
    ) \
    entry height whole heights

    ANIMATION_GRAVITY=500

    for entry in "${cases[@]}"; do
        IFS='|' read -r height whole heights <<< "${entry}"

        animation_bounce "${height}" "${whole}"

        [ "${REPLY}" == "${heights}" ] || { echo "${height}, whole ${whole}: ${REPLY}"; return 1; }
    done
}

@test "animation_load: a piece falls, bounces and rests: a pose for each frame in the air" {
    # C, two rows above its place, falls in two frames. Then it bounces a row: it lands, rises,
    # hangs and comes down. Letters cannot be split, so a half row would be dropped.
    printf 'B  C\nBA C\n==CC\nC ⇅1\n' > "${SMALL_ANIMATION}"

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    [ "${ANIMATION_POSES[*]:ANIMATION_FIRSTS[2]}" == "0 0 4 0 0 2 0 0 0 0 0 2 0 0 2" ]
    [ "${ANIMATION_RESTS[*]}" == "4 7 13" ]
}

@test "animation_load: several bounces come one after the other, each from its own landing" {
    # B, the lower A, is the column of blocks: it can bounce half rows. A bounce of a row, then one
    # of half a row: each starts with the landing.
    printf '█\n█\n' > "${SMALL_LOGO}"
    printf 'A\nA\n=\nA ⇅1 ⇅½\n' > "${SMALL_ANIMATION}"
    ANIMATION_GRAVITY=500

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    [ "${ANIMATION_LANDINGS[0]}" == "2 1" ]
    [ "${ANIMATION_POSES[*]}" == "0 0 4 0 0 3 0 0 1 0 0 0 0 0 1 0 0 2 0 0 2 0 0 1 0 0 0 0 0 1 0 0 1" ]
    [ "${ANIMATION_RESTS[*]}" == "12" ]
}

@test "animation_load: once it lands a piece rolls along the floor between its bounces, and rests in its place" {
    # <what it does once it lands>|<the columns aside and the half rows of each frame after its fall>
    # It falls 4 3 1. A roll is a frame a column further, after the frame it touches down; a bounce
    # rises and falls back where it is. After the last one it rests in its place.
    local cases=(
        "↷ ↶|0,0 1,0 0,0"
        "↷ ⇅1 ↶|0,0 1,0 1,1 1,2 1,2 1,1 1,0 0,0"
        "⇅1 ↷2 ↶2|0,0 0,1 0,2 0,2 0,1 0,0 1,0 2,0 1,0 0,0"
        "↷ · ↶|0,0 1,0 1,0 0,0"
    ) \
    entry expected landings pose poses index

    printf '█  \n█  \n' > "${SMALL_LOGO}"
    ANIMATION_GRAVITY=500

    for entry in "${cases[@]}"; do
        IFS='|' read -r landings expected <<< "${entry}"
        printf 'A\nA\n=\nA %s\n' "${landings}" > "${SMALL_ANIMATION}"

        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        # The frames after the fall: each pose is "0 <columns> <half rows>".
        poses=""
        for (( index = 3; index < ${#ANIMATION_POSES[@]}; index++ )); do
            pose="${ANIMATION_POSES[index]#0 }"
            poses+="${pose/ /,} "
        done
        [ "${poses% }" == "${expected}" ] || { echo "'${landings}': ${poses% }"; return 1; }
        [ "${ANIMATION_RESTS[0]}" -eq "$(( ${#ANIMATION_POSES[@]} + 1 ))" ]
    done
}

@test "animation_frame: a piece that rolls is drawn a column further in each frame of its roll" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # It falls 4 3 1 and lands in frame 4: it rolls in frames 5 and 6, back in 7 and 8, rests in 9.
    local cases=(
        "4|,,  █,  █,  ▀▀▀"
        "5|,,   █,   █,  ▀▀▀"
        "6|,,    █,    █,  ▀▀▀"
        "7|,,   █,   █,  ▀▀▀"
        "9|,,  █,  █,  ▀▀▀"
    ) \
    entry frame expected

    printf '█  \n█  \n' > "${SMALL_LOGO}"
    printf 'A\nA\n===\nA ↷2 ↶2\n' > "${SMALL_ANIMATION}"
    ANIMATION_GRAVITY=500
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "logo-animation.txt: start times follow the letters, no move after a landing, no stray character" {
    local row=0 \
          line \
          previous=-1 \
          skipped \
          start \
          tail

    animation_load "${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt" "${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt"

    for start in "${ANIMATION_STARTS[@]}"; do
        (( start >= previous )) || { echo "starts ${ANIMATION_STARTS[*]}"; return 1; }
        previous="${start}"
    done

    # The lines after the rows of the pieces. From the first ⇅, ↷ or ↶ on, nothing but those, waits
    # and their numbers: once it lands it moves no more. Each icon is taken out on its own: Bash 3.2
    # matches a bracket of multibyte characters by byte. And nothing the parser skips, as it would
    # have skipped a full stop written for a wait.
    while IFS= read -r line; do
        row=$(( row + 1 ))
        (( row > ${#ANIMATION_ART[@]} + 1 )) || continue
        line="${line%%#*}"
        [[ -n "${line//[[:space:]]/}" ]] || continue

        tail="${line}"
        tail="${tail//⇅/|}"
        tail="${tail//↷/|}"
        tail="${tail//↶/|}"
        [[ "${tail}" != *"|"* ]] || {
            tail="${tail#*|}"
            tail="${tail//·/}"
            [[ "${tail//|/}" =~ ^[0-9.½[:space:]]*$ ]] || { echo "a move after a landing: ${line}"; return 1; }
        }

        line="${line//[[:space:]]/}"
        _animation_parse "${line:1}"
        skipped="${REPLY##*|}"
        [[ -z "${skipped}" ]] || { echo "'${skipped}' is no icon: ${line}"; return 1; }
    done < "${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt"
}

@test "animation_load: a piece with a start time starts then, the others as the one ahead of it rests" {
    # <lines of moves, split by ;>|<the frame each piece starts from>|<the frame each one rests from>
    # A frame is 30 ms. Without a start time a piece starts as the one ahead of it rests.
    local cases=(
        "|0 4 7|4 7 10"
        "C @0.3|0 4 10|4 7 13"
        "B @0.09|0 3 6|4 6 9"
        "A @0.15;C @0.6|5 9 20|9 12 23"
    ) \
    entry moves starts rests

    for entry in "${cases[@]}"; do
        IFS='|' read -r moves starts rests <<< "${entry}"
        printf 'B  C\nBA C\n==CC\n%s\n' "${moves//;/${ANIMATION_NEWLINE}}" > "${SMALL_ANIMATION}"

        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        [ "${ANIMATION_STARTS[*]}" == "${starts}" ] || { echo "'${moves}': starts ${ANIMATION_STARTS[*]}"; return 1; }
        [ "${ANIMATION_RESTS[*]}" == "${rests}" ] || { echo "'${moves}': rests ${ANIMATION_RESTS[*]}"; return 1; }
    done
}

@test "animation_load: without an animation file there is no piece, the logo and its line are there from the start" {
    local cases=(
        ""
        "${BATS_TEST_TMPDIR}/missing.txt"
    ) \
    animation

    for animation in "${cases[@]}"; do
        animation_load "${SMALL_LOGO}" "${animation}"

        [ "${#ANIMATION_RESTS[@]}" -eq 0 ] || { echo "'${animation}': pieces"; return 1; }

        animation_frame 0 bar

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == ",,  A  C,  AB C,  ▀▀▀▀," ]
    done
}

@test "animation_load: the block logo is built from pieces, and none falls through one that rests" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    local height high low piece

    animation_load "${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt" "${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt"
    height="${#ANIMATION_ART[@]}"

    [ "${#ANIMATION_RESTS[@]}" -gt 0 ]

    for (( low = 0; low < ${#ANIMATION_RUNS[@]}; low++ )); do
        # The line is no part of a shape that falls.
        (( ANIMATION_RUN_ROWS[low] < height )) || continue
        (( ANIMATION_RUN_PIECES[low] >= 0 )) || {
            echo "row ${ANIMATION_RUN_ROWS[low]}, column ${ANIMATION_RUN_COLUMNS[low]}: no piece"

            return 1
        }

        # In its way: a run above it, over one of its columns, that is there from the start or
        # rests before it does. A fall can pass a half row between two frames, which a frame does not show.
        for (( high = 0; high < ${#ANIMATION_RUNS[@]}; high++ )); do
            (( ANIMATION_RUN_ROWS[high] < ANIMATION_RUN_ROWS[low] )) || continue
            piece="${ANIMATION_RUN_PIECES[high]}"
            (( piece < 0 )) || (( ANIMATION_RESTS[piece] < ANIMATION_RESTS[ANIMATION_RUN_PIECES[low]] )) || continue
            (( ANIMATION_RUN_COLUMNS[high] < ANIMATION_RUN_COLUMNS[low] + ${#ANIMATION_RUNS[low]} )) || continue
            (( ANIMATION_RUN_COLUMNS[low] < ANIMATION_RUN_COLUMNS[high] + ${#ANIMATION_RUNS[high]} )) || continue

            echo "piece ${ANIMATION_RUN_PIECES[low]} falls through piece ${ANIMATION_RUN_PIECES[high]}"

            return 1
        done
    done
}

@test "animation_frame: in the animation of the block logo no piece meets another one or leaves the logo" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # In a shell of its own: bats traces every command of a test, which makes a loop over all the
    # frames take minutes.
    export -f check_animation flatten
    run "${BASH}" -c "
        source '${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh'
        check_animation '${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt' '${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt'
    "

    echo "${output}"
    [ "${status}" -eq 0 ]
}

@test "check_animation: says the frame and the pieces in the air when a cell is hidden, after the touches" {
    # <moves>|<touches>|<what it says, nothing when it passes>
    # C goes down two rows, two columns to the left of its place: there it is over the B of A,
    # which rests. B starts in frame 1, while A falls, a column to the right of its place: there it
    # is over A, for a frame. C that comes from the right is outside the columns of the logo for
    # four frames.
    local cases=(
        "C ↓2 →2|0|frame 10, in the air C: 8 cells show, 9 are there"
        "B @0.03 ←|0|frame 2, in the air AB: 4 cells show, 5 are there"
        "B @0.03 ←|1|"
        "C ↓2 ←2|1|frame 9, in the air C: 7 cells show, 9 are there"
    ) \
    entry moves touches message expected

    export -f check_animation flatten

    for entry in "${cases[@]}"; do
        IFS='|' read -r moves touches message <<< "${entry}"
        printf 'B  C\nBA C\n==CC\n%s\n' "${moves}" > "${SMALL_ANIMATION}"
        expected=1
        [[ -n "${message}" ]] || expected=0

        run "${BASH}" -c "
            source '${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh'
            ANIMATION_GRAVITY=750
            check_animation '${SMALL_LOGO}' '${SMALL_ANIMATION}' '${touches}'
        "

        [ "${status}" -eq "${expected}" ] || { echo "${moves}, ${touches} touches: status ${status}"; return 1; }
        [ "${output}" == "${message}" ] || { echo "${moves}, ${touches} touches: ${output}"; return 1; }
    done
}

@test "animation_frame: the pieces fall one after the other, the last one completes the line, then it goes" {
    # <frame>|<base>|<style>|<lines of the frame, joined by commas>
    # The canvas: two rows of headroom, the two rows of the logo, the line. C starts in frame 7: its
    # part of the line is there then, a frame before it shows.
    local cases=(
        "0|bar||,,,,  ▀▀"
        "1|bar||   B,,,,  ▀▀"
        "2|bar||,   B,,,  ▀▀"
        "3|bar||,,   B,,  ▀▀"
        "4|bar||,,,   B,  ▀▀"
        "5|bar||  A,  A,,   B,  ▀▀"
        "6|bar||,  A,  A,   B,  ▀▀"
        "7|bar||,,  A,  AB,  ▀▀▀▀"
        "8|bar||     C,     C,  A,  AB,  ▀▀▀▀"
        "9|bar||,     C,  A  C,  AB,  ▀▀▀▀"
        "10|bar||,,  A  C,  AB C,  ▀▀▀▀"
        "10|flash||,,  A  C,  AB C,  ▀▀▀▀"
        "10|none||,,,  A  C,  AB C"
        "99|none||,,,  A  C,  AB C"
        "10|none|<W>|,,,  <W>A  <W>C,  <W>A<W>B <W>C"
    ) \
    entry frame base style expected

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame base style expected <<< "${entry}"

        animation_frame "${frame}" "${base}" "${style}"
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}, ${base}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "animation_frame: a piece with an early start time shows up while the one ahead of it falls its last rows" {
    # B starts in frame 2 and shows up in frame 3, as A is a row above its place. C starts in frame
    # 3 and shows up in frame 4, as B is.
    local cases=(
        "2|,   B,,,  ▀▀"
        "3|  A,  A,   B,,  ▀▀▀▀"
        "4|     C,  A  C,  A,   B,  ▀▀▀▀"
        "5|,     C,  A  C,  AB,  ▀▀▀▀"
        "6|,,  A  C,  AB C,  ▀▀▀▀"
    ) \
    entry frame expected

    printf 'B  C\nBA C\n==CC\nB @0.06\nC @0.09\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "animation_frame: what rests is text, the piece in the air is set over it at its column" {
    local set_at="${ANIMATION_ESCAPE}["

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # Frame 6: B, the two As, is one row above its place. A rests: the B in the second column. The
    # first column of the terminal is 1, and the logo starts behind an indent of 2.
    animation_frame 6 bar

    [ "${REPLY}" == "${ANIMATION_NEWLINE}${set_at}3GA${ANIMATION_NEWLINE}${set_at}3GA${ANIMATION_NEWLINE}   B${ANIMATION_NEWLINE}  ▀▀${ANIMATION_NEWLINE}" ]
}

@test "animation_frame: a piece that falls through one that rests is drawn over it, the script goes on" {
    printf 'A\nA\n' > "${SMALL_LOGO}"
    printf 'A\nB\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    # A rests in the top row from frame 3 on. At frame 6, B is on its way down in that row. The
    # line has no name in the file: it is there from the start.
    animation_frame 6 bar
    flatten "${REPLY}"

    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == ",,  A,,  ▀," ]
}

@test "_animation_path: the steps lead the piece to its place, whatever they are" {
    # <steps>|<poses in ANIMATION_POSES: turns columns half rows>|<frames until it rests>
    # The piece is C: its top is in row 0, so it starts two rows, four half rows, above its place.
    # Steps in parentheses take a frame together; one that cannot be taken goes, the others stay.
    local cases=(
        "(<v)|0 1 4 0 0 2|3"
        "(<vl)|1 1 4 0 0 2|3"
        "(<v)(<v)|0 2 4 0 1 2|3"
        "<(<vl)v|1 2 4 1 1 4 0 0 2|4"
        "(vvv)|0 0 4|2"
        "(<^)|0 1 4 0 0 4 0 0 2|4"
        "|0 0 4 0 0 2|3"
        "<|0 1 4 0 0 4 0 0 2|4"
        ">>|0 -2 4 0 -1 4 0 0 4 0 0 2|5"
        "r|7 0 4 0 0 4 0 0 2|4"
        "l|1 0 4 0 0 4 0 0 2|4"
        "rr|6 0 4 7 0 4 0 0 4 0 0 2|5"
        "(rr)|6 0 4 0 0 4 0 0 2|4"
        "<r<|7 2 4 7 1 4 0 1 4 0 0 4 0 0 2|6"
        "v<|0 1 4 0 1 2 0 0 2|4"
        "vvv|0 0 4 0 0 2|3"
        "<.|0 1 4 0 0 4 0 0 4 0 0 2|5"
        "<x?|0 1 4 0 0 4 0 0 2|4"
        "^|0 0 4 0 0 2|3"
        "v^|0 0 4 0 0 2 0 0 4 0 0 2|5"
    ) \
    entry steps poses frames

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r steps poses frames <<< "${entry}"
        ANIMATION_POSES=()

        _animation_path 2 "${steps}"

        [ "${ANIMATION_POSES[*]}" == "${poses}" ] || { echo "'${steps}': poses '${ANIMATION_POSES[*]}'"; return 1; }
        [ "${REPLY}" -eq "${frames}" ] || { echo "'${steps}': ${REPLY} frames"; return 1; }
    done
}

@test "animation_load: ANIMATION_POSES holds the moves then the fall between ANIMATION_STARTS and ANIMATION_RESTS" {
    # C is in the air from frame 8 to 11: two steps to the right, then its fall of two rows.
    printf 'B  C\nBA C\n==CC\nC →2\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    [ "${ANIMATION_STARTS[2]}" -eq 7 ]
    [ "${ANIMATION_RESTS[2]}" -eq 12 ]
    [ "${ANIMATION_POSES[ANIMATION_FIRSTS[2] + 0]}" == "0 -2 4" ]
    [ "${ANIMATION_POSES[ANIMATION_FIRSTS[2] + 1]}" == "0 -1 4" ]
    [ "${ANIMATION_POSES[ANIMATION_FIRSTS[2] + 2]}" == "0 0 4" ]
    [ "${ANIMATION_POSES[ANIMATION_FIRSTS[2] + 3]}" == "0 0 2" ]
}

@test "animation_frame: a piece makes its moves at the top, then falls" {
    # C comes from two columns to the left. Frame 8 is its first one.
    local cases=(
        "8|   C,   C,  A,  AB,  ▀▀▀▀"
        "9|    C,    C,  A,  AB,  ▀▀▀▀"
        "10|     C,     C,  A,  AB,  ▀▀▀▀"
        "11|,     C,  A  C,  AB,  ▀▀▀▀"
        "12|,,  A  C,  AB C,  ▀▀▀▀"
    ) \
    entry frame expected

    printf 'B  C\nBA C\n==CC\nC →2\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "animation_frame: a piece that fades in shows through the shades, then shows its cells" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # C comes from two columns to the left. Frame 8 is its first one, frame 11 its fourth.
    local cases=(
        "8|   ░,   ░,  A,  AB,  ▀▀▀▀"
        "9|    ▒,    ▒,  A,  AB,  ▀▀▀▀"
        "10|     ▓,     ▓,  A,  AB,  ▀▀▀▀"
        "11|,     C,  A  C,  AB,  ▀▀▀▀"
    ) \
    entry frame expected

    printf 'B  C\nBA C\n==CC\nC ░ →2\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "_animation_dim: scales the color of a style, in truecolor and in 256 colors (cube, grayscale, ANSI, trailing SGR)" {
    # <style>|<percent>|<attribute>|<result>
    # Blue is 62;143;176. Its nearest 256-color is 67: the steps 1, 2 and 3 of the color cube.
    # 255 is the brightest grayscale (level 23); 0-15 are standard ANSI palette entries.
    local cases=(
        "${ANIMATION_ESCAPE}[38;2;62;143;176m|100||${ANIMATION_ESCAPE}[38;2;62;143;176m"
        "${ANIMATION_ESCAPE}[38;2;62;143;176m|50||${ANIMATION_ESCAPE}[38;2;31;71;88m"
        "${ANIMATION_ESCAPE}[38;2;62;143;176m|25|2|${ANIMATION_ESCAPE}[2;38;2;15;35;44m"
        "${ANIMATION_ESCAPE}[1;38;2;62;143;176m|50||${ANIMATION_ESCAPE}[38;2;31;71;88m"
        "${ANIMATION_ESCAPE}[38;2;62;143;176;1m|50||${ANIMATION_ESCAPE}[38;2;31;71;88m"
        "${ANIMATION_ESCAPE}[38;5;67m|100||${ANIMATION_ESCAPE}[38;5;67m"
        "${ANIMATION_ESCAPE}[38;5;67m|50||${ANIMATION_ESCAPE}[38;5;23m"
        "${ANIMATION_ESCAPE}[38;5;67m|75|2|${ANIMATION_ESCAPE}[2;38;5;24m"
        "${ANIMATION_ESCAPE}[38;5;214;1m|50||${ANIMATION_ESCAPE}[38;5;94m"
        "${ANIMATION_ESCAPE}[38;5;255m|100||${ANIMATION_ESCAPE}[38;5;255m"
        "${ANIMATION_ESCAPE}[38;5;255m|50||${ANIMATION_ESCAPE}[38;5;243m"
        "${ANIMATION_ESCAPE}[38;5;232m|50||${ANIMATION_ESCAPE}[38;5;232m"
        "${ANIMATION_ESCAPE}[38;5;15m|50|2|${ANIMATION_ESCAPE}[2;38;5;15m"
        "${ANIMATION_ESCAPE}[38;5;0m|50||${ANIMATION_ESCAPE}[38;5;0m"
        "|50|2|"
    ) \
    entry style percent attribute expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r style percent attribute expected <<< "${entry}"

        _animation_dim "${style}" "${percent}" "${attribute}"

        [ "${REPLY}" == "${expected}" ] || { echo "'${style}' at ${percent}: '${REPLY}'"; return 1; }
    done
}

@test "_animation_pace: slow motion slows the frames down to two thirds of the way, then speeds them up" {
    # <moves, lines split by ;>|<frame>|<pace>
    # C is in the air from frame 8 to 11: its slowest is the third, four times as long, or as many
    # times as the number after its ~ says. With their start times B is in the air in frames 3 and 4,
    # C in frames 4 and 5: the slowest of the two sets the pace.
    local cases=(
        "C ~ →2|7|1000"
        "C ~ →2|8|1000"
        "C ~ →2|9|2500"
        "C ~ →2|10|4000"
        "C ~ →2|11|1000"
        "C ~ →2|12|1000"
        "C ~2 →2|9|1500"
        "C ~2 →2|10|2000"
        "C →2|10|1000"
        "B @0.06 ~;C @0.09 ~|3|1000"
        "B @0.06 ~;C @0.09 ~|4|4000"
        "B @0.06 ~;C @0.09 ~|5|4000"
        "B @0.06 ~;C @0.09 ~|6|1000"
        "B @0.06 ~2;C @0.09 ~|4|2000"
        "B @0.06 ~2;C @0.09 ~|5|4000"
    ) \
    entry moves frame pace

    for entry in "${cases[@]}"; do
        IFS='|' read -r moves frame pace <<< "${entry}"
        printf 'B  C\nBA C\n==CC\n%s\n' "${moves//;/${ANIMATION_NEWLINE}}" > "${SMALL_ANIMATION}"
        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        _animation_pace "${frame}"

        [ "${REPLY}" -eq "${pace}" ] || { echo "${moves}, frame ${frame}: ${REPLY}"; return 1; }
    done
}

@test "animation_wait: waits the milliseconds, skipping sleep when 0 ms" {
    # <milliseconds>|<seconds slept, empty when sleep is skipped>
    local cases=(
        "0|"
        "30|0.030"
        "75|0.075"
        "120|0.120"
        "1500|1.500"
    ) \
    entry milliseconds seconds slept

    sleep() { slept="${1}"; }
    # A shell without a clock.
    _animation_now() { REPLY=0; }

    for entry in "${cases[@]}"; do
        IFS='|' read -r milliseconds seconds <<< "${entry}"
        slept=""

        animation_wait "${milliseconds}"

        [ "${slept}" == "${seconds}" ] || { echo "${milliseconds}: '${slept}'"; return 1; }
    done
}

@test "animation_wait: what it is late by comes off, unless that is as long as the wait itself" {
    # <when the wait before is due to end>|<now>|<milliseconds>|<seconds it sleeps>|<when it is due
    # to end>. The times are in microseconds. The first wait, on time, 12 ms late, a part of a
    # millisecond, late by nearly all of it (skips sleep), by all of it, the clock set back, no clock.
    local cases=(
        "0|5000000|30|0.030|5030000"
        "5000000|5000000|30|0.030|5030000"
        "5000000|5012000|30|0.018|5030000"
        "5000000|5012600|30|0.017|5030000"
        "5000000|5029999|30||5030000"
        "5000000|5030000|30|0.030|5060000"
        "5000000|4990000|30|0.030|5020000"
        "30000|0|30|0.030|30000"
    ) \
    due entry expected milliseconds now seconds slept

    sleep() { slept="${1}"; }
    _animation_now() { REPLY="${now}"; }

    for entry in "${cases[@]}"; do
        IFS='|' read -r due now milliseconds seconds expected <<< "${entry}"
        ANIMATION_DUE="${due}"
        slept=""

        animation_wait "${milliseconds}"

        [ "${slept}" == "${seconds}" ] || { echo "${entry}: sleeps '${slept}'"; return 1; }
        [ "${ANIMATION_DUE}" -eq "${expected}" ] || { echo "${entry}: due ${ANIMATION_DUE}"; return 1; }
    done
}

@test "_animation_now: microseconds, 0 in a shell without a clock" {
    _animation_now

    if (( BASH_VERSINFO[0] < 5 )); then
        [ "${REPLY}" -eq 0 ]
    else
        # As date says, which is asked later.
        (( $(date +%s) - REPLY / 1000000 <= 5 ))
    fi
}

@test "animation_frame: nothing of a piece is drawn outside the columns of the logo" {
    # <moves>|<frame>|<lines of the frame, joined by commas>
    # The logo is four columns wide. C starts two columns to the right of the last one: not seen
    # until it is over its place. B, the As in the first column, starts a column before it.
    local cases=(
        "C ←2|8|,,  A,  AB,  ▀▀▀▀"
        "C ←2|9|,,  A,  AB,  ▀▀▀▀"
        "C ←2|10|     C,     C,  A,  AB,  ▀▀▀▀"
        "B →|5|,,,   B,  ▀▀"
        "B →|6|  A,  A,,   B,  ▀▀"
    ) \
    entry moves frame expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r moves frame expected <<< "${entry}"
        printf 'B  C\nBA C\n==CC\n%s\n' "${moves}" > "${SMALL_ANIMATION}"
        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "${moves}, frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "_animation_sprite: a piece of blocks is turned square by square" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <piece>|<eighth turns to the right>|<phase>|<the runs of the sprite: row,column,text>
    # A is a T of five squares: three side by side, two below the one in the middle. B is two
    # squares one above the other, and two of shade beside them. Phase 1 is half a row lower: every
    # square one lower.
    local cases=(
        "0|0|0|0,0,▀█▀ 1,1,▀ "
        "0|0|1|0,0,▄▄▄ 1,1,█ "
        "0|2|0|0,0,▄▄█ 1,2,▀ "
        "0|4|0|0,1,█ 1,0,▀▀▀ "
        "0|4|1|0,1,▄ 1,0,▄█▄ "
        "0|6|0|0,0,█▄▄ 1,0,▀ "
        "1|2|0|0,0,▀▀ "
        "1|4|0|0,0,░█ "
    ) \
    entry piece turns phase sprite

    printf '▀█▀ █░\n ▀\n' > "${SMALL_LOGO}"
    printf 'AAA BB\n A\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r piece turns phase sprite <<< "${entry}"

        _animation_sprite "${piece}" "${turns}" "${phase}"

        [ "${ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE + turns * ANIMATION_PHASES + phase]}" == "${sprite}" ] || {
            echo "piece ${piece}, ${turns} turns, phase ${phase}: ${ANIMATION_SPRITES[piece * ANIMATION_SPRITE_STRIDE + turns * ANIMATION_PHASES + phase]}"

            return 1
        }
    done
}

@test "_animation_sprite: half a row lower, a piece that starts in the lower half of a cell keeps that half" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <phase>|<the runs of the sprite: row,column,text>
    # The piece is a lower half over a full cell: three squares from the second one down.
    local cases=(
        "0|0,0,▄ 1,0,█ "
        "1|1,0,█ 2,0,▀ "
    ) \
    entry phase sprite

    printf '▄\n█\n' > "${SMALL_LOGO}"
    printf 'A\nA\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r phase sprite <<< "${entry}"

        _animation_sprite 0 0 "${phase}"

        [ "${ANIMATION_SPRITES[phase]}" == "${sprite}" ] || { echo "phase ${phase}: ${ANIMATION_SPRITES[phase]}"; return 1; }
    done
}

@test "_animation_sprite: a piece of other characters stays upright" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    _animation_sprite 1 6

    [ "${ANIMATION_SPRITES[28]}" == "0,0,A 1,0,A " ]
}

@test "_animation_sprite: an eighth turn tilts the squares about the middle of the piece" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <piece>|<eighth turns to the right>|<phase>|<the runs of the sprite: row,column,text>
    # A is a + of five squares, three half rows high and three columns wide: tilted it is an ×, and
    # a quarter turn more leaves it one. B is a bar of three squares: tilted to the right its left
    # end goes up a square and its right end down one, a diagonal.
    local cases=(
        "0|1|0|0,0,▀▄▀ 1,0,▀ 1,2,▀ "
        "0|1|1|0,0,▄ 0,2,▄ 1,0,▄▀▄ "
        "0|3|0|0,0,▀▄▀ 1,0,▀ 1,2,▀ "
        "1|1|0|0,0,▀▄ 1,2,▀ "
    ) \
    entry piece turns phase sprite

    printf ' ▄ ▀▀▀\n▀█▀\n' > "${SMALL_LOGO}"
    printf ' A BBB\nAAA\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r piece turns phase sprite <<< "${entry}"

        _animation_sprite "${piece}" "${turns}" "${phase}"

        [ "${REPLY}" == "${sprite}" ] || { echo "piece ${piece}, ${turns} eighths, phase ${phase}: ${REPLY}"; return 1; }
    done
}

@test "_animation_sprite: at a scale each square is a block, centered over its columns, its bottom kept" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <scale>|<phase>|<the runs of the sprite: row,column,text>
    # A is the T of five squares, three half rows high and three columns wide. Twice as big it is
    # six of each: it reaches a column further on each side and three half rows higher, its bottom
    # where it was. At 1000 it is the sprite it has.
    local cases=(
        "1000|0|0,0,▀█▀ 1,1,▀ "
        "2000|0|-2,-1,▄▄▄▄▄▄ -1,-1,▀▀██▀▀ 0,1,██ 1,1,▀▀ "
        "2000|1|-1,-1,██████ 0,1,██ 1,1,██ "
        "1500|0|-1,-1,▀██▀▀ 0,0,██ 1,0,▀▀ "
    ) \
    entry scale phase sprite

    printf '▀█▀ █░\n ▀\n' > "${SMALL_LOGO}"
    printf 'AAA BB\n A\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r scale phase sprite <<< "${entry}"

        _animation_sprite 0 0 "${phase}" "${scale}"

        [ "${REPLY}" == "${sprite}" ] || { echo "scale ${scale}, phase ${phase}: ${REPLY}"; return 1; }
    done

    # A sprite at a scale is for one frame: the one the piece has as it stands is still there.
    [ "${ANIMATION_SPRITES[0]}" == "0,0,▀█▀ 1,1,▀ " ]
}

@test "animation_frame: a piece that starts bigger moves at that size, in front, past the columns of the logo" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # A starts a column to the right of its place, twice as big: four columns from the one before
    # its own, and the half row above the top of the headroom is not drawn. The canvas reaches its
    # last column. Once it rests it has its own size.
    printf '▀▀\n' > "${SMALL_LOGO}"
    printf 'AA\n==\nA ⤢2 ←\n' > "${SMALL_ANIMATION}"
    ANIMATION_GRAVITY=500

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    [ "${ANIMATION_SCALED[0]}" == "-1,-1,▄▄▄▄ 0,-1,▀▀▀▀ " ]
    [ "${ANIMATION_REACH}" -eq 4 ]

    animation_frame 1 bar
    flatten "${REPLY}"
    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "  ▀▀▀▀,,,  ▀▀," ] || { echo "frame 1: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }

    animation_frame "${ANIMATION_RESTS[0]}" bar
    flatten "${REPLY}"
    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == ",,  ▀▀,  ▀▀," ] || { echo "at rest: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
}

@test "animation_load: a piece that starts bigger shrinks as it comes down, in its moves as in its fall" {
    # <its line>|<the pose of a frame>|<its sprite there>
    # A starts two rows above its place, twice as big. A move to the side keeps it there and as big.
    # A row down, also in a diagonal, takes it halfway: one and a half times as big. It shrinks on
    # from there as it falls, as it would have from the top.
    local cases=(
        "A ⤢2 ←|1|-1,-1,▄▄▄▄ 0,-1,▀▀▀▀ "
        "A ⤢2 ↓|1|-1,0,▄▄▄ 0,0,▀▀▀ "
        "A ⤢2 ↙|1|-1,0,▄▄▄ 0,0,▀▀▀ "
        "A ⤢2 ↓|2|0,0,▄▄▄ "
    ) \
    entry line pose expected

    printf '▀▀\n' > "${SMALL_LOGO}"
    ANIMATION_GRAVITY=500

    for entry in "${cases[@]}"; do
        IFS='|' read -r line pose expected <<< "${entry}"
        printf 'AA\n==\n%s\n' "${line}" > "${SMALL_ANIMATION}"

        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        [ "${ANIMATION_SCALED[0]}" == "-1,-1,▄▄▄▄ 0,-1,▀▀▀▀ " ] || { echo "${line}, at the top: ${ANIMATION_SCALED[0]}"; return 1; }
        [ "${ANIMATION_SCALED[pose]}" == "${expected}" ] || { echo "${line}, frame ${pose}: ${ANIMATION_SCALED[pose]}"; return 1; }
    done
}

@test "_animation_scale: the scale where the fall starts, its own size where it lands, never bigger on the way down" {
    # <scale>|<half rows the fall starts from>: every height from there down to the landing.
    local cases=(
        "2000|10"
        "2000|4"
        "1500|7"
        "3000|1"
    ) \
    entry from height last scale

    for entry in "${cases[@]}"; do
        IFS='|' read -r scale from <<< "${entry}"

        _animation_scale "${scale}" "${from}" "${from}"
        [ "${REPLY}" -eq "${scale}" ] || { echo "${scale} at the start of a fall of ${from}: ${REPLY}"; return 1; }
        _animation_scale "${scale}" 0 "${from}"
        [ "${REPLY}" -eq 1000 ] || { echo "${scale} once a fall of ${from} lands: ${REPLY}"; return 1; }

        last="${scale}"
        for (( height = from; height >= 0; height-- )); do
            _animation_scale "${scale}" "${height}" "${from}"
            (( REPLY >= 1000 && REPLY <= last )) || { echo "${scale} from ${from}, at ${height}: ${REPLY} after ${last}"; return 1; }
            last="${REPLY}"
        done
    done
}

@test "animation_load: a piece with a shade or with other characters than the blocks moves in whole rows only" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <logo>|<pieces>|<whole: 1 for each piece in whole rows only>
    # The T is all blocks, the piece beside it has a shade. Letters cannot be cut in halves.
    local cases=(
        '▀█▀ █░\n ▀|AAA BB\n A|0 1'
        'A  C\nAB C|B  C\nBA C|1 1 1'
    ) \
    entry logo pieces whole

    for entry in "${cases[@]}"; do
        IFS='|' read -r logo pieces whole <<< "${entry}"
        printf '%b\n' "${logo}" > "${SMALL_LOGO}"
        printf '%b\n' "${pieces}" > "${SMALL_ANIMATION}"

        animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

        [ "${ANIMATION_WHOLE[*]}" == "${whole}" ] || { echo "${logo}: ${ANIMATION_WHOLE[*]}"; return 1; }
    done
}

@test "animation_frame: a piece between two rows is drawn half a row lower, in the cells of both" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # <pose: turns columns half rows>|<lines of frame 1, joined by commas>
    # The T rests in rows 0 and 1, under two rows of headroom. Four half rows above its place it is
    # at the top; three half rows above it straddles the lines.
    local cases=(
        "0 0 4|  ▀█▀,   ▀,,,  ▀▀▀"
        "0 0 3|  ▄▄▄,   █,,,  ▀▀▀"
        "0 0 2|,  ▀█▀,   ▀,,  ▀▀▀"
        "0 0 1|,  ▄▄▄,   █,,  ▀▀▀"
    ) \
    entry pose expected

    printf '▀█▀\n ▀\n' > "${SMALL_LOGO}"
    printf 'AAA\n A\n===\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    _animation_sprite 0 0 1

    for entry in "${cases[@]}"; do
        IFS='|' read -r pose expected <<< "${entry}"
        # The pose of its first frame.
        ANIMATION_POSES[ANIMATION_FIRSTS[0]]="${pose}"

        animation_frame 1 bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "${pose}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

@test "animation_frame: a piece that is turned shows its turned sprite until it turns upright" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    # The T starts a quarter turn to the left of upright and turns right in its first step. Its top
    # is in row 0: two rows of headroom to fall. It starts in frame 0, and so does the line.
    local cases=(
        "1|  █▄▄,  ▀,,,  ▀▀▀"
        "2|  ▀█▀,   ▀,,,  ▀▀▀"
        "3|,  ▀█▀,   ▀,,  ▀▀▀"
        "4|,,  ▀█▀,   ▀,  ▀▀▀"
    ) \
    entry frame expected

    printf '▀█▀\n ▀\n' > "${SMALL_LOGO}"
    printf 'AAA\n A\nAAA\nA ⟳\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    for entry in "${cases[@]}"; do
        IFS='|' read -r frame expected <<< "${entry}"

        animation_frame "${frame}" bar
        flatten "${REPLY}"

        [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "${expected}," ] || { echo "frame ${frame}: ${REPLY//${ANIMATION_NEWLINE}/,}"; return 1; }
    done
}

# --- animation_play ---------------------------------------------------------

@test "animation_play: the pieces fall, the complete line flickers twice, then the logo does" {
    local drawn

    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    ANIMATION_STYLE_TEXT="<W>"
    # Stands in for the drawing: notes the frame, what the logo stands on, and the style.
    _animation_draw() { shift; echo "$*"; }

    drawn="$(animation_play 2> /dev/null)"

    [ "${drawn}" == "$(printf '%s\n' \
        "1 bar" "2 bar" "3 bar" "4 bar" "5 bar" "6 bar" "7 bar" "8 bar" "9 bar" \
        "10 bar" "10 flash" "10 bar" "10 flash" \
        "10 none" "10 none <W>" "10 none" "10 none <W>" "10 final")" ]
}

@test "animation_play: the frames last longer while a piece in slow motion is in the air" {
    local drawn

    printf 'B  C\nBA C\n==CC\nC ~ →2\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    # Stands in for the drawing: notes how long the frame stays, and the frame.
    _animation_draw() { echo "${1} ${2}"; }

    drawn="$(animation_play 2> /dev/null)"

    # C is in the air from frame 8 to 11, the frames last 27 ms or longer. The flickers keep their
    # own pace, the last frame stays.
    [ "${drawn}" == "$(printf '%s\n' \
        "27 1" "27 2" "27 3" "27 4" "27 5" "27 6" "27 7" \
        "27 8" "67 9" "108 10" "27 11" \
        "120 12" "120 12" "120 12" "120 12" "120 12" "120 12" "120 12" "120 12" "0 12")" ]
}

@test "animation_play: without pieces nothing falls, the line and the logo still flicker" {
    local drawn

    animation_load "${SMALL_LOGO}"
    ANIMATION_STYLE_TEXT="<W>"
    _animation_draw() { shift; echo "$*"; }

    drawn="$(animation_play 2> /dev/null)"

    [ "${drawn}" == "$(printf '%s\n' \
        "0 bar" "0 flash" "0 bar" "0 flash" \
        "0 none" "0 none <W>" "0 none" "0 none <W>" "0 final")" ]
}

@test "animation_frame: once the art is in place each row takes a style of its own in turn, as specify colors its banner" {
    # <art, rows split by />|<scale>|<styles of the rows, - for none>|<the end of the canvas, its rows
    # split by />: a row lower, in the row of the line. At twice its size the rows are the halves of
    # the art with its shadow; a blank row takes no style. Without styles of their own the rows take
    # the colors of the pieces.
    local cases=(
        "A  C/AB C|1|-|  <1>A  C/  <2>AB C/"
        "▀▀/▄▄|1|-|  <1>▀▀/  <2>▄▄/"
        "▄▄|2|-|/  <1>████╗/"
        "A  C/AB C|1|<a>,<b>|  <a>A  C/  <b>AB C/"
        "▀▀/▀▀/▀▀|1|<a>,<b>|  <a>▀▀/  <b>▀▀/  <a>▀▀/"
    ) \
    entry art scale styles expected

    ANIMATION_COLORS=("<1>" "<2>" "<3>")

    for entry in "${cases[@]}"; do
        IFS='|' read -r art ANIMATION_SCALE styles expected <<< "${entry}"
        ANIMATION_ROW_STYLES=()
        [[ "${styles}" == "-" ]] || IFS=',' read -r -a ANIMATION_ROW_STYLES <<< "${styles}"
        printf '%s\n' "${art//\//${ANIMATION_NEWLINE}}" > "${BATS_TEST_TMPDIR}/art.txt"
        animation_load "${BATS_TEST_TMPDIR}/art.txt"
        _animation_shadow

        animation_frame 0 final
        [[ "${REPLY//${ANIMATION_NEWLINE}//}" == *"${expected}" ]] ||
            { echo "${entry}: '${REPLY//${ANIMATION_NEWLINE}//}'"; return 1; }
    done
}

# --- twice the size, and specify's shadow ----------------------------------

@test "_animation_double: each cell two columns and two rows, a half block in the row of its half, anything else in both" {
    # <text>|<half: 0 the upper row, 1 the lower one>|<that row>
    local cases=(
        "█|0|██"
        "█|1|██"
        "▀|0|██"
        "▀|1|  "
        "▄|0|  "
        "▄|1|██"
        "░|1|░░"
        "▓|0|▓▓"
        "A|1|AA"
        " |0|  "
        "▀█ ▄|0|████    "
        "▀█ ▄|1|  ██  ██"
    ) \
    entry text half expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r text half expected <<< "${entry}"

        _animation_double "${text}" "${half}"
        [ "${REPLY}" == "${expected}" ] || { echo "${entry}: '${REPLY}'"; return 1; }
    done
}

@test "_animation_outline: specify's shadow, the outline of the blocks moved half a cell, in each line it can have" {
    # <rows of blocks>|<the rows with the shadow>, rows split by /: an edge and a corner, an edge
    # down, a corner inside, two corners that touch, a filled o, where a line runs over the fill and
    # the fill stays where none does, and a fill alone, which casts no line.
    local cases=(
        "██/  |██╗/╚═╝"
        "██/██/  |██╗/██║/╚═╝"
        "████/██  /    |████╗/██╔═╝/╚═╝"
        "  ██/██  /    |  ██╗/██╬═╝/╚═╝"
        "██████/██  ██/██░░██/██████/      |██████╗/██╔═██║/██║░██║/██████║/╚═════╝"
        "  /░░/  |/░░/"
    ) \
    entry blocks expected rows shown index

    for entry in "${cases[@]}"; do
        IFS='|' read -r blocks expected <<< "${entry}"
        IFS='/' read -r -a rows <<< "${blocks}"

        _animation_outline "${rows[@]}"

        shown="${ANIMATION_SHADOWED[0]}"
        for (( index = 1; index < ${#ANIMATION_SHADOWED[@]}; index++ )); do
            shown+="/${ANIMATION_SHADOWED[index]}"
        done
        [ "${shown}" == "${expected}" ] || { echo "${blocks}: '${shown}'"; return 1; }
    done
}

@test "_animation_shadow: at twice its size the block logo with specify's shadow, the fill of d and o behind its line, nothing at its own size" {
    # The upper half of the first row has no ink: the rows are the eight halves of the logo's rows.
    local expected=(
        ""
        "          ██╗             ██╗     ████╗ ██╗ ██╗"
        "    ████████║ ████████╗ ██████╗   ██╔═╝ ╚═╝ ██║   ████████╗ ████████╗"
        "    ██╔═══██║ ██╔═══██║ ╚═██╔═╝   ██║   ██╗ ██║   ██╔═══██║ ██╔═════╝"
        "    ██║░░░██║ ██║░░░██║   ██║   ██████╗ ██║ ██║   ████████║ ████████╗"
        "    ██║░░░██║ ██║░░░██║   ██║   ╚═██╔═╝ ██║ ██║   ██╔═════╝ ╚═════██║"
        "██╗ ████████║ ████████║   ████╗   ██║   ██║ ████╗ ████████╗ ████████║"
        "╚═╝ ╚═══════╝ ╚═══════╝   ╚═══╝   ╚═╝   ╚═╝ ╚═══╝ ╚═══════╝ ╚═══════╝"
    ) \
    index

    animation_load "${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt"
    _animation_shadow
    [ "${#ANIMATION_SHADOWED[@]}" -eq 0 ]

    ANIMATION_SCALE=2
    _animation_shadow

    [ "${#ANIMATION_SHADOWED[@]}" -eq "${#expected[@]}" ]
    for (( index = 0; index < ${#expected[@]}; index++ )); do
        [ "${ANIMATION_SHADOWED[index]}" == "${expected[index]}" ] ||
            { echo "row ${index}: '${ANIMATION_SHADOWED[index]}'"; return 1; }
    done
}

@test "animation_frame: at twice the size every frame of the block logo is the frame at its size, each cell doubled" {
    local big \
          doubled \
          frame \
          half \
          landed \
          line \
          line_doubled \
          small

    animation_load "${BATS_TEST_DIRNAME}/../assets/logo/logo-blocks.txt" "${BATS_TEST_DIRNAME}/../assets/logo/logo-animation.txt"
    _animation_landed
    landed="${REPLY}"

    # Every fifth frame, each with pieces in other poses: turned, tilted, bigger, fading in.
    for (( frame = 1; frame <= landed; frame += 5 )); do
        ANIMATION_SCALE=1
        animation_frame "${frame}" bar
        flatten "${REPLY}"
        small="${REPLY%"${ANIMATION_NEWLINE}"}"

        # Each line of it twice, the upper and the lower halves of its cells, behind the indent.
        doubled=""
        while IFS= read -r line; do
            for half in 0 1; do
                _animation_double "${line#"${ANIMATION_INDENT}"}" "${half}"
                line_doubled="${ANIMATION_INDENT}${REPLY}"
                [[ -n "${line}" ]] || line_doubled=""
                doubled+="${line_doubled%"${line_doubled##*[! ]}"}${ANIMATION_NEWLINE}"
            done
        done <<< "${small}"

        ANIMATION_SCALE=2
        animation_frame "${frame}" bar
        flatten "${REPLY}"
        big=""
        while IFS= read -r line; do
            big+="${line%"${line##*[! ]}"}${ANIMATION_NEWLINE}"
        done <<< "${REPLY%"${ANIMATION_NEWLINE}"}"

        [ "${big}" == "${doubled}" ] || { echo "frame ${frame}:"; echo "${big}"; echo "${doubled}"; return 1; }
    done
}

@test "animation_play: at twice its size the art gets specify's shadow and slides to the top" {
    local drawn \
          redraw

    printf '▀▀\n' > "${BATS_TEST_TMPDIR}/bar.txt"
    animation_load "${BATS_TEST_TMPDIR}/bar.txt"
    ANIMATION_SCALE=2
    # The final slide step erases 6 rows (4 blank + 2 logo rows) and leaves 3 empty lines above the logo.
    redraw="${ANIMATION_ESCAPE}[?2026h${ANIMATION_ESCAPE}[6A${ANIMATION_ESCAPE}[J"

    drawn="$(animation_play 2>&1)"

    # The last frame: three blank lines above the art doubled with its shadow.
    [ "${drawn##*"${redraw}"}" == $'\n\n\n  ████╗\n  ╚═══╝\n'"${ANIMATION_ESCAPE}[?2026l" ]
}

# --- edge cases & regressions ----------------------------------------------

@test "animation_load: reloading at scale 1 after scale 2 clears stale shadow" {
    printf '▀▀\n' > "${BATS_TEST_TMPDIR}/first.txt"
    animation_load "${BATS_TEST_TMPDIR}/first.txt"
    ANIMATION_SCALE=2
    _animation_shadow
    [ "${#ANIMATION_SHADOWED[@]}" -gt 0 ]

    ANIMATION_SCALE=1
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    [ "${#ANIMATION_SHADOWED[@]}" -eq 0 ]

    animation_frame 0 final
    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == ",,,  A  C,  AB C," ]
}

@test "animation_bounce: empty fall under set -u returns empty without unbound variable error" {
    run "${BASH}" -c "
        set -Eeuo pipefail
        source '${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh'
        ANIMATION_GRAVITY=1000
        animation_bounce 1
        printf '%s' \"\${REPLY}\"
    "

    [ "${status}" -eq 0 ]
    [ "${output}" == "" ]
}

@test "animation_load: bar-only piece with an odd turn does not crash under set -u" {
    printf '▀▀\n' > "${BATS_TEST_TMPDIR}/bar-only.txt"
    printf '  \nAA\nA ⟳½\n' > "${BATS_TEST_TMPDIR}/bar-only-anim.txt"

    run "${BASH}" -c "
        set -Eeuo pipefail
        source '${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh'
        animation_load '${BATS_TEST_TMPDIR}/bar-only.txt' '${BATS_TEST_TMPDIR}/bar-only-anim.txt'
        animation_frame 1 bar
    "

    [ "${status}" -eq 0 ]
}

@test "animation_frame: trimmed sprite strings without trailing space terminate cleanly" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    # Strip trailing spaces from sprites to verify the run parser never loops infinitely.
    ANIMATION_SPRITES[0]="0,0,B"
    ANIMATION_SPRITES[16]="0,0,A 1,0,A"

    animation_frame 1 bar
    flatten "${REPLY}"
    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "   B,,,,  ▀▀," ]

    animation_frame 5 bar
    flatten "${REPLY}"
    [ "${REPLY//${ANIMATION_NEWLINE}/,}" == "  A,  A,,   B,  ▀▀," ]
}

@test "_animation_milliseconds: malformed timestamps with extra dots do not error" {
    local cases=(
        "0.72|720"
        "2.01|2010"
        "1.2.3|1200"
        "1..2|1000"
        ".|0"
        "|0"
    ) \
    entry text expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r text expected <<< "${entry}"

        _animation_milliseconds "${text}"

        [ "${REPLY}" -eq "${expected}" ] || { echo "'${text}': ${REPLY}"; return 1; }
    done
}

@test "animation_frame: empty ANIMATION_COLORS does not divide by zero" {
    printf 'B  C\nBA C\n==CC\nC ░ →2\n' > "${SMALL_ANIMATION}"
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"
    ANIMATION_COLORS=()
    ANIMATION_ROW_STYLES=()
    animation_set_fades

    local base
    for base in bar flash none final; do
        animation_frame 8 "${base}"
        [ -n "${REPLY}" ]
    done
}

@test "animation_main: rejects non-UTF-8 locales with exit status 2" {
    run env LC_ALL=C "${BASH}" "${BATS_TEST_DIRNAME}/../scripts/animation/animation.sh" "${SMALL_LOGO}"

    [ "${status}" -eq 2 ]
    [[ "${output}" == *"UTF-8"* ]]
}

@test "animation_canvas_height: returns headroom + art height + bar row scaled" {
    animation_load "${SMALL_LOGO}" "${SMALL_ANIMATION}"

    ANIMATION_SCALE=1
    animation_canvas_height
    [ "${REPLY}" -eq 5 ]

    animation_canvas_height 2
    [ "${REPLY}" -eq 10 ]

    animation_canvas_height 2 4
    [ "${REPLY}" -eq 14 ]
}

@test "_animation_paint_eyes: inverts truecolor, 256-color, or reverse video when colors are off" {
    local esc="${ANIMATION_ESCAPE}" \
          reset="${ANIMATION_ESCAPE}[0m" \
          entry style glyphs expected
    local cases=(
        "${esc}[38;2;177;185;249m|▪▪|${esc}[48;2;177;185;249m${esc}[38;2;11;12;17m▪▪${reset}${esc}[38;2;177;185;249m"
        "${esc}[38;2;177;185;249m|▪━|${esc}[48;2;177;185;249m${esc}[38;2;11;12;17m▪━${reset}${esc}[38;2;177;185;249m"
        "${esc}[38;5;147m|▪▪|${esc}[48;5;147m${esc}[38;5;232m▪▪${reset}${esc}[38;5;147m"
        "|▪▪|${esc}[7m▪▪${esc}[27m"
        "<1>|▪▪|▪▪"
    )

    ANIMATION_RESET="${reset}"
    for entry in "${cases[@]}"; do
        IFS='|' read -r style glyphs expected <<< "${entry}"
        _animation_paint_eyes "${style}" "${glyphs}"
        [ "${REPLY}" == "${expected}" ] || { echo "${entry}: '${REPLY}'"; return 1; }
    done
}

@test "animation_frame: piece marked with ◉ gets open eyes on final and winks on wink at scale 2" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    local esc="${ANIMATION_ESCAPE}" \
          row_color="${ANIMATION_ESCAPE}[38;2;177;185;249m" \
          eye_open="${ANIMATION_ESCAPE}[48;2;177;185;249m${ANIMATION_ESCAPE}[38;2;11;12;17m▪▪${ANIMATION_ESCAPE}[0m${ANIMATION_ESCAPE}[38;2;177;185;249m" \
          eye_wink="${ANIMATION_ESCAPE}[48;2;177;185;249m${ANIMATION_ESCAPE}[38;2;11;12;17m▪━${ANIMATION_ESCAPE}[0m${ANIMATION_ESCAPE}[38;2;177;185;249m"

    printf '▀ ▀\n' > "${BATS_TEST_TMPDIR}/dot.txt"
    printf 'A =\n===\nA ◉\n' > "${BATS_TEST_TMPDIR}/dot-anim.txt"
    animation_load "${BATS_TEST_TMPDIR}/dot.txt" "${BATS_TEST_TMPDIR}/dot-anim.txt"
    ANIMATION_SCALE=2
    ANIMATION_RESET="${esc}[0m"
    ANIMATION_ROW_STYLES=("${row_color}" "${esc}[38;2;255;255;255m")
    _animation_shadow

    animation_frame "${ANIMATION_RESTS[0]}" final
    [[ "${REPLY}" == *"${row_color}${eye_open}╗ ██╗"* ]]

    animation_frame "${ANIMATION_RESTS[0]}" wink
    [[ "${REPLY}" == *"${row_color}${eye_wink}╗ ██╗"* ]]

    # At scale 1 the single cell is too small for eyes: piece stays unchanged.
    ANIMATION_SCALE=1
    _animation_shadow
    animation_frame "${ANIMATION_RESTS[0]}" final
    [[ "${REPLY}" == *"▀ ▀"* ]]
    [[ "${REPLY}" != *"▪"* ]]
}

@test "animation_eye_glyph: cycles all three expression beats and repeats" {
    # Beat 1 (0..32): hollow ○○ -> glance -> blink -> wink -> happy -> rest
    # Beat 2 (33..67): solid ●● -> fisheye ◉◉ -> glance -> blink -> wink -> happy -> rest
    # Beat 3 (68..86): short ○○ -> wink -> rest; then wraps back to tick 0.
    local cases=(
        "0|○○"
        "4|▝▝"
        "7|▘▘"
        "12|━━"
        "15|▪━"
        "18|◠◠"
        "25|▪▪"
        "33|●●"
        "35|◉◉"
        "38|▝▝"
        "49|▪━"
        "68|○○"
        "71|▪━"
        "80|▪▪"
        "87|○○"
        "120|●●"
    ) \
    entry tick expected

    for entry in "${cases[@]}"; do
        IFS='|' read -r tick expected <<< "${entry}"
        animation_eye_glyph "${tick}"
        [ "${REPLY}" == "${expected}" ] || { echo "tick ${tick}: '${REPLY}'"; return 1; }
    done

    # Sad 3-beat mood cycle (Beat 1: 0..32, Beat 2: 33..66, Beat 3: 67..83; total 84 ticks).
    local sad_cases=(
        "0|┳┳"
        "4|▖▖"
        "7|▗▗"
        "10|··"
        "12|━━"
        "16|╥╥"
        "20|▾▾"
        "23|▗▖"
        "33|××"
        "36|╭╮"
        "40|▖▗"
        "46|──"
        "48|▃▃"
        "51|▄▄"
        "54|╰╯"
        "57|┬┬"
        "67|▾▾"
        "70|╥╥"
        "74|··"
        "84|┳┳"
    )
    for entry in "${sad_cases[@]}"; do
        IFS='|' read -r tick expected <<< "${entry}"
        animation_eye_glyph "${tick}" sad
        [ "${REPLY}" == "${expected}" ] || { echo "sad tick ${tick}: '${REPLY}'"; return 1; }
    done
}

@test "animation_play: piece with ◉ slides to the top, then plays Beat 1 expressions and rests open" {
    (( ${#ANIMATION_FULL} == 1 )) || skip "the shell counts bytes, not characters, in this locale"

    local drawn

    printf '▀\n' > "${BATS_TEST_TMPDIR}/dot.txt"
    printf 'A\n=\nA ◉\n' > "${BATS_TEST_TMPDIR}/dot-anim.txt"
    animation_load "${BATS_TEST_TMPDIR}/dot.txt" "${BATS_TEST_TMPDIR}/dot-anim.txt"
    _animation_draw_settled() { printf '%s:%s:%s\n' "${2}" "${3}" "${4}"; }

    ANIMATION_SCALE=2
    drawn="$(animation_play 2> /dev/null)"
    # Slides pad 5..3 first (leaving 3 empty lines), then plays Beat 1 expressions at pad 3, ending ▪▪.
    [[ "${drawn}" == *"8:5:"* ]]
    [[ "${drawn}" == *"6:3:"* ]]
    [[ "${drawn}" == *"5:3:"*"○○"* ]]
    [[ "${drawn}" == *"5:3:"*"▝▝"* ]]
    [[ "${drawn}" == *"5:3:"*"▘▘"* ]]
    [[ "${drawn}" == *"5:3:"*"━━"* ]]
    [[ "${drawn}" == *"5:3:"*"▪━"* ]]
    [[ "${drawn}" == *"5:3:"*"◠◠"* ]]
    [[ "${drawn##*5:3:}" == *"▪▪"* ]]

    # With ANIMATION_DEFER_EYES=1 (used by progress_banner), eyes wait for progress_confirm.
    ANIMATION_DEFER_EYES=1
    drawn="$(animation_play 2> /dev/null)"
    [[ "${drawn}" == *"6:3:"* ]]
    [[ "${drawn}" != *"○○"* ]]
    [[ "${drawn}" != *"▪━"* ]]
    ANIMATION_DEFER_EYES=0

    # At scale 1 leading=3 already matches ANIMATION_TOP_PADDING=3, and no eye expressions run.
    ANIMATION_SCALE=1
    drawn="$(animation_play 2> /dev/null)"
    [[ "${drawn}" != *"○○"* ]]
    [[ "${drawn}" != *"▪━"* ]]
}

@test "animation_pointer_push and animation_pointer_pop: emit OSC 22 arrow set/reset only when enabled" {
    local before_exit \
          out

    # Disabled by default in a pipe (non-tty stderr).
    out="$(animation_pointer_push 2>&1; animation_pointer_pop 2>&1)"
    [ -z "${out}" ]

    # Enabled: emits plain OSC 22 set (no > prefix, Ghostty-compatible) and resets once depth hits 0.
    before_exit="$(trap -p EXIT)"
    out="$(
        _animation_pointer_enabled() { return 0; }
        animation_pointer_push 2>&1
        animation_pointer_push pointer 2>&1
        animation_pointer_pop 2>&1
        animation_pointer_pop 2>&1
        animation_pointer_pop 2>&1
    )"
    [ "${out}" == "${ANIMATION_ESCAPE}]22;default${ANIMATION_ST}${ANIMATION_ESCAPE}]22;pointer${ANIMATION_ST}${ANIMATION_ESCAPE}]22;${ANIMATION_ST}" ]
    [ "$(trap -p EXIT)" == "${before_exit}" ]
}
