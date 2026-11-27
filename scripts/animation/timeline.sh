#!/usr/bin/env bash

# When and where each piece is: its poses, frame after frame, and the pace of the frames. Part of
# scripts/animation/animation.sh.

# Sets the constants of the timeline, see animation_setup.
animation_timeline_init() {
    # Rows above the art. A piece starts at the top of them, makes its moves and falls from there.
    readonly ANIMATION_HEADROOM=2
    # Milliseconds of a frame in the scene file: the unit its start times are counted in. How long a
    # frame stays is ANIMATION_DELAY_MS.
    readonly ANIMATION_FRAME_MS=30
    # A piece in slow motion, marked with a ~ in the scene file: while it is in the air the frames
    # last longer, up to this many times as long, or as many as the number after the ~ says. They
    # slow down until it is two thirds of its way, then speed up until it lands. What else is in the
    # air goes at the same pace.
    readonly ANIMATION_SLOWEST=4
    # Gravity: how much faster a falling piece gets in each frame, in thousandths of a half row per
    # frame. With 750 a fall of two or three rows takes as many frames as a row per frame would.
    ANIMATION_GRAVITY=500
}

# usage: animation_fall <half rows> [whole] [gravity]  (REPLY: a height for each frame of the fall)
# The heights above its place, in half rows, of a piece that falls from that high: it gets faster
# in each frame. The first one is where it starts, and the last one is still above its place: in
# the frame after, it is there. With whole 1 the heights are whole rows, an even number of half
# rows, for a piece that cannot be split in halves, see ANIMATION_WHOLE. A gravity other than
# ANIMATION_GRAVITY makes it faster or slower. The unit can be any other: the progress line counts
# cells.
animation_fall() {
    local position=$(( ${1} * 1000 )) \
          whole="${2:-0}" \
          gravity="${3:-${ANIMATION_GRAVITY}}" \
          speed=0 \
          height

    REPLY=""

    while :; do
        speed=$(( speed + gravity ))
        position=$(( position - speed ))
        (( position > 0 )) || break

        # Rounded up: above its place until it lands.
        height=$(( (position + 999) / 1000 ))
        (( whole == 0 )) || height=$(( (height + 1) / 2 * 2 ))
        REPLY+="${height} "
    done

    REPLY="${REPLY% }"
}

# usage: animation_bounce <half rows> [whole]  (REPLY: a height for each frame of the bounce)
# The heights of a piece that bounces that high when it lands: the landing, then the fall played
# backwards while it rises, then the fall. A piece in whole rows only bounces whole rows: a half
# is dropped.
animation_bounce() {
    local height="${1}" \
          whole="${2:-0}" \
          heights=() \
          rise="" \
          index

    REPLY=""
    (( whole == 0 )) || height=$(( height / 2 * 2 ))
    (( height > 0 )) || return 0

    animation_fall "${height}" "${whole}"
    read -r -a heights <<< "${REPLY}"
    for (( index = ${#heights[@]} - 1; index >= 0; index-- )); do
        rise+="${heights[index]} "
    done

    REPLY="0 ${rise}${heights[*]}"
}

# usage: animation_scale <scale> <half rows> <from>  (REPLY: the scale there, in thousandths)
# How a piece that starts bigger, see ANIMATION_SCALES, shrinks as it comes down: at <half rows>
# above its place, when it starts <from> half rows above it. Where it starts it has its scale, once
# it lands its own size, 1000.
animation_scale() {
    local scale="${1}" \
          height="${2}" \
          from="${3}"

    REPLY=1000
    (( from > 0 )) || return 0

    # In step with the height: it nears its own size as it nears its place.
    REPLY=$(( 1000 + (scale - 1000) * height / from ))
}

# usage: animation_path <piece> <steps>  (REPLY: the frames from its start until it rests)
# Makes the poses of a piece from its steps: its path, see ANIMATION_PATHS, then its fall and what
# it does once it lands, see ANIMATION_LANDINGS. They go to the end of ANIMATION_POSES, a pose for
# each frame it is in the air. A step takes a frame:
#   <  a column to the left      r  an eighth turn to the right     ^  a row up
#   >  a column to the right     l  an eighth turn to the left      v  a row down
#   .  wait
# Steps in parentheses take a frame together: (<vll) is a column to the left, a row down and a
# quarter turn to the left at once.
# The steps are written as they happen, and the piece starts where they lead back to. So after the
# last one it is always upright in its columns, and falls the rows that are left, faster and
# faster, see animation_fall. It starts at the top of the headroom. Any other character is skipped,
# and so is a row down for a piece that has no row left to fall, or a row up for one at the top.
# A piece that starts bigger, see ANIMATION_SCALES, shrinks as it comes down, in its moves and its
# fall, see animation_scale. It lands, bounces and rolls at its own size.
# The steps below share the locals of this function: the steps that are kept and their frames, the
# path, the pose the piece is in, its turns, its columns aside and its half rows above its place,
# and the half rows it starts from.
animation_path() {
    local piece="${1}" \
          steps="${2}" \
          scale="${ANIMATION_SCALES[piece]:-1000}" \
          aside=0 \
          frames=0 \
          kept="" \
          path="" \
          turns=0 \
          above \
          from

    animation_backtrack "${piece}" "${steps}"
    from="${above}"
    ANIMATION_FIRSTS[piece]="${#ANIMATION_POSES[@]}"
    animation_moves "${piece}"
    ANIMATION_PATHS[piece]="${path% }"
    animation_drop "${piece}"

    # The frames of the path and of what follows it, and the frame it rests from.
    REPLY=$(( frames + REPLY + 1 ))
}

# usage: animation_take_frame <steps>  (REPLY: the steps of the frame at index)
# A step of animation_backtrack and animation_moves: a frame is a step, or the steps in parentheses
# that happen together. It moves their index on to the last character of the frame.
animation_take_frame() {
    REPLY="${1:index:1}"
    [[ "${REPLY}" == "(" ]] || return 0

    REPLY="${1:index + 1}"
    REPLY="${REPLY%%")"*}"
    index=$(( index + ${#REPLY} + 1 ))
}

# usage: animation_backtrack <piece> <steps>
# A step of animation_path: back from the end, upright in its columns, where the piece has to start,
# see animation_keep_step. It starts at the top of the headroom. A frame is kept with the steps of it
# that are, and goes when none is.
animation_backtrack() {
    local piece="${1}" \
          steps="${2}" \
          frame \
          index \
          joined \
          place \
          rows \
          step \
          top

    top=$(( ANIMATION_TOPS[piece] + ANIMATION_HEADROOM ))
    above=$(( top * 2 ))
    rows="${top}"

    for (( index = 0; index < ${#steps}; index++ )); do
        animation_take_frame "${steps}"
        frame="${REPLY}"
        joined=""
        for (( place = 0; place < ${#frame}; place++ )); do
            step="${frame:place:1}"
            animation_keep_step "${step}" || continue
            joined+="${step}"
        done
        [[ -n "${joined}" ]] || continue

        (( ${#joined} < 2 )) || joined="(${joined})"
        kept+="${joined}"
        frames=$(( frames + 1 ))
    done

    turns=$(( turns % 8 ))
}

# usage: animation_keep_step <step>
# A step of animation_backtrack: the step undone, from the pose after it to the one before it. The
# rows are counted as they come, so that the piece neither falls through its place nor rises out of
# the headroom: false for a step that would, and for any other character. Such a step is not kept.
animation_keep_step() {
    case "${1}" in
        "<") aside=$(( aside + 1 )) ;;
        ">") aside=$(( aside - 1 )) ;;
        r) turns=$(( turns + 7 )) ;;
        l) turns=$(( turns + 1 )) ;;
        v)
            (( rows > 0 )) || return 1
            rows=$(( rows - 1 ))
            ;;
        "^")
            (( rows < top )) || return 1
            rows=$(( rows + 1 ))
            ;;
        .) ;;
        *) return 1 ;;
    esac
}

# usage: animation_moves <piece>
# A step of animation_path: forward from where the piece starts, the pose before each frame it kept,
# and the sprite of each turn that is seen, at the scale of its height.
animation_moves() {
    local piece="${1}" \
          frame \
          index \
          place

    for (( index = 0; index < ${#kept}; index++ )); do
        animation_take_frame "${kept}"
        frame="${REPLY}"

        path+="${turns},${aside},${above} "
        ANIMATION_POSES+=("${turns} ${aside} ${above}")
        [[ -n "${ANIMATION_SPRITES[(piece * 8 + turns) * 2]:-}" ]] || animation_sprite "${piece}" "${turns}"
        animation_scale "${scale}" "${above}" "${from}"
        animation_scaled "${piece}" "${turns}" "${aside}" "${above}" "${REPLY}"

        for (( place = 0; place < ${#frame}; place++ )); do
            case "${frame:place:1}" in
                "<") aside=$(( aside - 1 )) ;;
                ">") aside=$(( aside + 1 )) ;;
                r) turns=$(( (turns + 1) % 8 )) ;;
                l) turns=$(( (turns + 7) % 8 )) ;;
                v) above=$(( above - 2 )) ;;
                "^") above=$(( above + 2 )) ;;
            esac
        done
    done
}

# usage: animation_drop <piece>  (REPLY: its frames in the air from here)
# A step of animation_path: upright in its columns, the piece falls, bigger at first if it starts
# bigger, then does what it does once it lands, see animation_land: a pose for each frame.
animation_drop() {
    local piece="${1}" \
          whole="${ANIMATION_WHOLE[piece]:-0}" \
          falls=() \
          lands=() \
          index \
          land

    animation_fall "${above}" "${whole}"
    read -r -a falls <<< "${REPLY}"
    for (( index = 0; index < ${#falls[@]}; index++ )); do
        animation_drop_pose "${piece}" 0 "${falls[index]}"
        (( scale == 1000 )) || {
            animation_scale "${scale}" "${falls[index]}" "${from}"
            animation_scaled "${piece}" 0 0 "${falls[index]}" "${REPLY}"
        }
    done

    animation_land "${piece}" "${whole}"
    read -r -a lands <<< "${REPLY}"
    for (( index = 0; index < ${#lands[@]}; index++ )); do
        land="${lands[index]}"
        animation_drop_pose "${piece}" "${land%,*}" "${land#*,}"
    done

    REPLY=$(( ${#falls[@]} + ${#lands[@]} ))
}

# usage: animation_drop_pose <piece> <columns> <half rows>
# A step of animation_drop: the pose of a frame, upright, that many columns aside and half rows
# above its place. Between two rows it is drawn with the sprite half a row lower.
animation_drop_pose() {
    local piece="${1}" \
          aside="${2}" \
          height="${3}"

    ANIMATION_POSES+=("0 ${aside} ${height}")
    (( height % 2 == 0 )) || [[ -n "${ANIMATION_SPRITES[piece * 16 + 1]:-}" ]] || animation_sprite "${piece}" 0 1
}

# usage: animation_land <piece> <whole>  (REPLY: "<columns>,<half rows>" for each frame once it lands)
# A step of animation_drop: what the piece does once it lands, see ANIMATION_LANDINGS, one after the
# other: a bounce rises and falls back where it is, see animation_bounce, a roll takes it a column
# along the floor, a wait keeps it a frame where it is. Each one that comes after a landing starts
# with the frame it touches down. After the last one it rests, in its place. A bounce that is
# dropped is nothing.
animation_land() {
    local piece="${1}" \
          whole="${2}" \
          aside=0 \
          frames="" \
          landed=1 \
          heights=() \
          landings=() \
          height \
          index \
          landing \
          step

    read -r -a landings <<< "${ANIMATION_LANDINGS[piece]:-0}"

    for (( index = 0; index < ${#landings[@]}; index++ )); do
        landing="${landings[index]}"

        case "${landing}" in
            "<" | ">" | ".")
                (( landed == 0 )) || frames+="${aside},0 "
                landed=0
                step=0
                [[ "${landing}" != ">" ]] || step=1
                [[ "${landing}" != "<" ]] || step=-1
                aside=$(( aside + step ))
                frames+="${aside},0 "
                ;;
            *)
                animation_bounce "${landing}" "${whole}"
                [[ -n "${REPLY}" ]] || continue

                (( landed == 0 )) || frames+="${aside},0 "
                landed=1
                read -r -a heights <<< "${REPLY#0 }"
                for (( height = 0; height < ${#heights[@]}; height++ )); do
                    frames+="${aside},${heights[height]} "
                done
                ;;
        esac
    done

    REPLY="${frames% }"
}

# usage: animation_pose <piece> <frame>  (REPLY: "<turns> <columns> <half rows>")
# The pose of a piece in that frame, see ANIMATION_POSES. Empty when it is not in the air: before
# it starts, and once it rests.
animation_pose() {
    local piece="${1}" \
          frame="${2}"

    REPLY=""
    (( ANIMATION_STARTS[piece] < frame && frame < ANIMATION_RESTS[piece] )) || return 0

    REPLY="${ANIMATION_POSES[ANIMATION_FIRSTS[piece] + frame - ANIMATION_STARTS[piece] - 1]}"
}

# usage: animation_pace <frame>  (REPLY: how long the frame lasts, in thousandths of the delay)
# 1000, or slower while a piece in slow motion is in the air, see animation_piece_pace: the slowest
# of them sets the pace. Only those are asked: the others go at 1000, every frame.
animation_pace() {
    local frame="${1}" \
          slowest=1000 \
          piece

    for (( piece = 0; piece < ${#ANIMATION_RESTS[@]}; piece++ )); do
        (( ANIMATION_SLOWS[piece] > 0 )) || continue
        (( ANIMATION_STARTS[piece] < frame && frame < ANIMATION_RESTS[piece] )) || continue

        animation_piece_pace "${piece}" "${frame}"
        (( REPLY <= slowest )) || slowest="${REPLY}"
    done

    REPLY="${slowest}"
}

# usage: animation_piece_pace <piece> <frame>  (REPLY: the pace it asks for, in thousandths)
# A step of animation_pace, for a piece in slow motion that is in the air in that frame, see
# ANIMATION_SLOWEST. From its first frame in the air to the frame two thirds of the way, it goes from
# 1000 to its slow motion times that, see ANIMATION_SLOWS, then back to 1000 by its last one.
animation_piece_pace() {
    local piece="${1}" \
          frame="${2}" \
          age \
          last \
          peak \
          rise \
          span

    REPLY=1000

    # Counted from 0: the frame it is in and its last one in the air.
    age=$(( frame - ANIMATION_STARTS[piece] - 1 ))
    last=$(( ANIMATION_RESTS[piece] - ANIMATION_STARTS[piece] - 2 ))
    peak=$(( (2 * last + 1) / 3 ))
    rise="${age}"
    span="${peak}"
    (( age <= peak )) || {
        rise=$(( last - age ))
        span=$(( last - peak ))
    }
    (( span > 0 )) || return 0

    REPLY=$(( 1000 + (ANIMATION_SLOWS[piece] - 1) * 1000 * rise / span ))
}

# usage: animation_milliseconds <seconds>  (REPLY: milliseconds)
# Bash has no fractions: the seconds are read as whole milliseconds, a fourth decimal is dropped.
animation_milliseconds() {
    local whole="${1%%.*}" \
          fraction

    fraction="${1#"${whole}"}"
    fraction="${fraction#.}000"
    REPLY=$(( 10#${whole:-0} * 1000 + 10#${fraction:0:3} ))
}

# usage: animation_frames <seconds>  (REPLY: frames, the nearest whole number)
# A time of the scene in frames of ANIMATION_FRAME_MS.
animation_frames() {
    animation_milliseconds "${1}"
    REPLY=$(( (REPLY + ANIMATION_FRAME_MS / 2) / ANIMATION_FRAME_MS ))
}
