#!/usr/bin/env bash

# A small animation framework for the terminal. A scene is text art cut into pieces: one after the
# other, each piece makes its moves at the top, falls into its place and rests there, frame after
# frame. The framework draws the frames and waits between them. What a scene looks like comes from
# its files, its colors from the client. It needs nothing from the scripts around it.
# Sourced, it defines its functions and its state: a client sets the styles and the indent, see
# animation_setup, then calls animation_load and animation_play. Run, it plays a scene, see
# animation_main.
# Cells are cut by column, which needs a shell that counts characters, not bytes: a UTF-8 locale.

# Sources the modules and sets their constants and state, once: sourced twice, the framework keeps
# what it has, also the styles a client set. Each module holds only functions; its constants are
# set by its init function.
animation_setup() {
    [[ -z "${ANIMATION_DIR:-}" ]] || return 0

    ANIMATION_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    readonly ANIMATION_DIR
    _animation_define

    # shellcheck source=scripts/animation/scene.sh
    . "${ANIMATION_DIR}/scene.sh"
    # shellcheck source=scripts/animation/sprite.sh
    . "${ANIMATION_DIR}/sprite.sh"
    # shellcheck source=scripts/animation/timeline.sh
    . "${ANIMATION_DIR}/timeline.sh"
    # shellcheck source=scripts/animation/render.sh
    . "${ANIMATION_DIR}/render.sh"
    # shellcheck source=scripts/animation/clock.sh
    . "${ANIMATION_DIR}/clock.sh"

    _animation_scene_init
    _animation_timeline_init
    _animation_render_init
    _animation_clock_init
    animation_set_fades
}

# A step of animation_setup: the constants all modules use, and the styles a client sets. Those are
# the sequence that ends a style, empty when colors are off. The styles of the pieces, one after the
# other in the order they come, at least one; once the art is in place also of its rows, unless the
# rows have styles of their own, from the top, in turn. The style of what belongs to no piece, and of
# the text the line and then the art flicker to. The indent the canvas is drawn behind. The size it
# is drawn at: 1, or 2 for twice its size with specify's shadow at the end, see _animation_double.
_animation_define() {
    readonly ANIMATION_ESCAPE=$'\033'
    readonly ANIMATION_ST=$'\033\\'
    readonly ANIMATION_NEWLINE=$'\n'
    # The cells of the block characters: what a piece that turns can be made of. The upper half is
    # also the cell of the line under the art: the pieces land on that line and complete it.
    readonly ANIMATION_FULL="█"
    readonly ANIMATION_UPPER="▀"
    readonly ANIMATION_LOWER="▄"
    readonly ANIMATION_SHADE="░"
    # Sprite slots per piece in ANIMATION_SPRITES: eight eighth-turns, two half-row phases each.
    readonly ANIMATION_TURNS=8
    readonly ANIMATION_PHASES=2
    readonly ANIMATION_SPRITE_STRIDE=$(( ANIMATION_TURNS * ANIMATION_PHASES ))

    ANIMATION_RESET=""
    ANIMATION_COLORS=("")
    ANIMATION_ROW_STYLES=()
    ANIMATION_STYLE_STATIC=""
    ANIMATION_STYLE_TEXT=""
    ANIMATION_STYLE_EYE=""
    ANIMATION_INDENT=""
    ANIMATION_SCALE=1
}

# usage: animation_main <art file> [scene file] [scale]
# Plays the scene on stderr, without colors and without a client, at twice its size with a 2:
#   bash scripts/animation/animation.sh assets/logo/logo-blocks.txt assets/logo/logo-animation.txt 2
# Not main: a client that sources the framework keeps its own.
animation_main() {
    set -Eeuo pipefail

    (( ${#ANIMATION_FULL} == 1 )) || {
        printf 'animation: a UTF-8 locale is required\n' >&2

        return 2
    }

    ANIMATION_SCALE="${3:-1}"
    [[ "${ANIMATION_SCALE}" == 1 || "${ANIMATION_SCALE}" == 2 ]] || {
        printf 'animation: the scale is 1 or 2, not %s\n' "${ANIMATION_SCALE}" >&2

        return 2
    }

    trap 'animation_pointer_pop' EXIT INT TERM

    animation_load "${1:?art file required}" "${2:-}"
    animation_play
}

animation_setup
# As scripts/install.sh: run, it plays, sourced, it only defines.
[[ "${BASH_SOURCE[0]}" != "${0}" ]] || animation_main "$@"
