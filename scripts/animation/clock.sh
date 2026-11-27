#!/usr/bin/env bash

# Time: how long each frame stays, and the whole animation from the first frame to the last. Part
# of scripts/animation/animation.sh.

# Sets the constants of the clock, see animation_setup.
animation_clock_init() {
    # Milliseconds a frame stays while a piece moves, longer in slow motion, see animation_pace.
    readonly ANIMATION_DELAY_MS=27
    # Milliseconds a frame stays while the line, and then the complete art, flicker between their
    # colors and the text style.
    readonly ANIMATION_BLINK_MS=120
    # How often the line, and then the art, turn to the text style while they flicker.
    readonly ANIMATION_FLICKERS=2

    # When the last wait was due to end, in microseconds, see animation_wait.
    ANIMATION_DUE=0
}

# usage: animation_now  (REPLY: the time in microseconds, 0 without a clock: before Bash 5)
animation_now() {
    REPLY="${EPOCHREALTIME:-0}"
    # The locale says what stands between the seconds and their fraction.
    REPLY="${REPLY//[!0-9]/}"
}

# usage: animation_wait <milliseconds>
# The one wait of the framework, so that a test can stand in for it and run without waiting. It
# counts from when the wait before was due to end: a sleep that ends late, and what drawing a frame
# takes, come off, so that they do not add up. After a break as long as the wait itself, or without
# a clock, it waits all of the milliseconds.
animation_wait() {
    local microseconds=$(( ${1} * 1000 )) \
          late \
          milliseconds \
          seconds

    animation_now
    late=$(( REPLY - ANIMATION_DUE ))
    (( late >= 0 && late < microseconds )) || late=0
    ANIMATION_DUE=$(( REPLY - late + microseconds ))

    milliseconds=$(( (microseconds - late) / 1000 ))
    printf -v seconds '%d.%03d' "$(( milliseconds / 1000 ))" "$(( milliseconds % 1000 ))"
    sleep "${seconds}"
}

# Plays the scene like a game of falling blocks. The pieces come down one after the other and
# complete the line under the art, see animation_play_pieces. The complete line flickers between
# its colors and the text style and goes, and the art drops into the row of the line. There it
# flickers the same way, see animation_flicker, and ends with a color of the pieces for each row, as
# specify colors its banner, at twice its size with specify's shadow, see animation_shadow.
animation_play() {
    local landed

    animation_landed
    landed="${REPLY}"
    animation_shadow

    # The canvas with what is there from the start makes the room that every frame is drawn over.
    animation_frame 0 bar
    printf '%s' "${REPLY}" >&2

    animation_play_pieces "${landed}"
    animation_flicker "${landed}" bar flash
    animation_flicker "${landed}" none none "${ANIMATION_STYLE_TEXT}"
    animation_draw 0 "${landed}" final
}

# usage: animation_landed  (REPLY: the frame the last piece to land rests from)
# Start times need not follow the letters. Without pieces the art is complete from the start: 0. An
# index, as Bash 3.2 calls an empty array unbound.
animation_landed() {
    local piece

    REPLY=0
    for (( piece = 0; piece < ${#ANIMATION_RESTS[@]}; piece++ )); do
        (( ANIMATION_RESTS[piece] <= REPLY )) || REPLY="${ANIMATION_RESTS[piece]}"
    done
}

# usage: animation_play_pieces <landed>
# A step of animation_play: the frames until the last piece rests, a frame of ANIMATION_DELAY_MS
# each, longer in slow motion, see animation_pace.
animation_play_pieces() {
    local landed="${1}" \
          frame

    for (( frame = 1; frame < landed; frame++ )); do
        animation_pace "${frame}"
        animation_draw "$(( ANIMATION_DELAY_MS * REPLY / 1000 ))" "${frame}" bar
    done
}

# usage: animation_flicker <frame> <base> <other base> [style]
# A step of animation_play: the art of that frame flickers ANIMATION_FLICKERS times between the two
# bases, the other one in the style if there is one, ANIMATION_BLINK_MS each. See animation_frame for
# the bases.
animation_flicker() {
    local frame="${1}" \
          base="${2}" \
          other="${3}" \
          style="${4:-}" \
          flicker

    for (( flicker = 0; flicker < ANIMATION_FLICKERS; flicker++ )); do
        animation_draw "${ANIMATION_BLINK_MS}" "${frame}" "${base}"
        animation_draw "${ANIMATION_BLINK_MS}" "${frame}" "${other}" ${style:+"${style}"}
    done
}
