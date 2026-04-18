#!/usr/bin/env bash

# ripples in your terminal, using a cellular automaton
#
# The rule is a Greenberg-Hastings excitable medium. Every cell is either
#   resting    - becomes excited if a neighbour is excited
#   excited    - starts recovering on the next generation
#   recovering - returns to resting after a few generations
# A single excited cell therefore grows into an expanding ring, and because a
# front can't enter recovering cells, two fronts that meet annihilate.
# On its own that rule grows polygons, so each excited cell also carries its
# ripple's origin, and a resting neighbour only fires once a wave moving at
# constant speed could have reached it. That keeps the rings round.
#
# Only excited and recovering cells are stored, so a generation costs time
# proportional to the length of the fronts rather than the size of the screen.
# Unless ripples cancel, nothing can block one, so the rule grows each age's
# front only once, and every ripple of that age reuses its shape.

if ((BASH_VERSINFO[0] < 5)); then
	printf 'Error: ripples.sh requires Bash 5.0 or higher. You have %s.\n' "$BASH_VERSION" >&2
	exit 2
fi

# EPOCHREALTIME and read -t use
# the locale's decimal separator
LC_ALL=C

# ------ settings ------
interval=1	# seconds between ripples
ripplesCancel=0 # if ripples should cancel each other
mixRipples=0	# if cells where ripples touch take on both their colors added
singleColor=''	# empty for a random color per ripple

framesPerSecond=''	# empty keeps generationUsec
generationUsec=60000
trailLength=4	# generations a cell stays lit before it rests
maxRipples=32

# ------ terminal escape codes ------
ESC=$'\e'
ALT_SCREEN_ON="${ESC}[?1049h"
ALT_SCREEN_OFF="${ESC}[?1049l"
CURSOR_HIDE="${ESC}[?25l"
CURSOR_SHOW="${ESC}[?25h"
LINE_WRAP_OFF="${ESC}[?7l"
LINE_WRAP_ON="${ESC}[?7h"
CLEAR_SCREEN="${ESC}[2J"
STYLE_RESET="${ESC}[0m"

# terminals that support these
# draw a whole frame at once
SYNC_UPDATE_START="${ESC}[?2026h"
SYNC_UPDATE_END="${ESC}[?2026l"

# Pre-made styles for cell ages,
# missing the color number
BOLD_COLOR="${ESC}[0;1;38;5;"
NORMAL_COLOR="${ESC}[0;38;5;"
DIM_COLOR="${ESC}[0;2;38;5;"

# ------ appearance ------
# Each index is a step of a cell's fade, spread over its trail

# Fading effect for cell ages
stylesByCellAge=(
	"$BOLD_COLOR"
	"$NORMAL_COLOR"
	"$NORMAL_COLOR"
	"$DIM_COLOR"
)

# Glyphs representation of a cell
glyphsByLifeStage=(
	'@Oo.'	# young
	'Oo..'	# middle-aged
	'o...'	# old
)

# Placeholders in a saved drawing, which gets
# repainted as it ages: the glyph, and the
# style of a mixed cell that has its own color
GLYPH_SLOT='_'
STYLE_SLOT='~'

# ------ command line ------
usage() {
	cat <<-'HELP'
	Usage: ripples.sh [OPTIONS]

	Ripples in your terminal, grown by a cellular automaton.
	Press q or Ctrl-C to quit.

	Options:
	  -i, --interval SECONDS  average time between new ripples; may be
	                          fractional (default: 1)
	  -c, --cancel            ripples cancel each other out where they meet
	                          (default: they pass through each other)
	  -m, --mix               where ripples touch, those cells take on both
	                          colors added together, like light, until
	                          they fade. Can't be used with --cancel
	  -C, --color COLOR       draw every ripple in one color instead of random
	                          ones. COLOR is a 256-color number (0-255) or one
	                          of: red, orange, yellow, green, cyan, blue,
	                          purple, magenta, pink, white
	  -f, --fps FPS           generations per second, 1-60: how fast the
	                          ripples spread (default: about 17)
	  -t, --trail LENGTH      generations a cell stays lit behind a front,
	                          2-16 (default: 4)
	  -n, --max-ripples N     most ripples on screen at once, 1-256
	                          (default: 32)
	  -h, --help              show this help
	HELP
}

die() {
	printf 'Error: %s\n' "$1" >&2
	exit 1
}

parseOptions() {
	while (($#)); do
		case "$1" in
			-h|--help) usage; exit 0 ;;

			-c|--cancel) ripplesCancel=1 ;;

			-m|--mix) mixRipples=1 ;;

			-i|--interval)
				(($# >= 2)) || die "$1 requires a value"
				interval="$2"
				shift
				;;

			--interval=*) interval="${1#*=}" ;;

			-C|--color)
				(($# >= 2)) || die "$1 requires a value"
				singleColor="$2"
				shift
				;;

			--color=*) singleColor="${1#*=}" ;;

			-f|--fps)
				(($# >= 2)) || die "$1 requires a value"
				framesPerSecond="$2"
				shift
				;;

			--fps=*) framesPerSecond="${1#*=}" ;;

			-t|--trail)
				(($# >= 2)) || die "$1 requires a value"
				trailLength="$2"
				shift
				;;

			--trail=*) trailLength="${1#*=}" ;;

			-n|--max-ripples)
				(($# >= 2)) || die "$1 requires a value"
				maxRipples="$2"
				shift
				;;

			--max-ripples=*) maxRipples="${1#*=}" ;;

			*) die "unknown option: $1 (see --help)" ;;
		esac
		shift
	done
}

# so turn "1.5" into intervalUsec=1.500.000
parseInterval() {
	if [[ ! "$interval" =~ ^([0-9]{0,9})(\.([0-9]*))?$ ]]; then
		die "--interval ($interval) must be a positive number of seconds"
	fi

	local wholeSeconds="${BASH_REMATCH[1]}"
	local fractionDigits="${BASH_REMATCH[3]}000000"
	local microseconds="${fractionDigits:0:6}"

	# 10# stops numbers with leading zeros from being read as octal
	intervalUsec=$((10#0$wholeSeconds * 1000000 + 10#$microseconds))

	if ((intervalUsec == 0)); then
		die "--interval ($interval) must be greater than 0"
	fi
}

# Set wholeNumber to option $1's value $2, which must be from $3 to $4
parseWholeNumber() {
	if [[ ! "$2" =~ ^[0-9]{1,9}$ ]] || ((10#$2 < $3 || 10#$2 > $4)); then
		die "$1 ($2) must be a whole number from $3 to $4"
	fi

	wholeNumber=$((10#$2))
}

# A trail of one generation lets cells fire again right behind the front,
# which doubles it
parseNumbers() {
	parseWholeNumber --trail "$trailLength" 2 16
	trailLength=$wholeNumber

	parseWholeNumber --max-ripples "$maxRipples" 1 256
	maxRipples=$wholeNumber

	if [[ -z "$framesPerSecond" ]]; then return; fi

	parseWholeNumber --fps "$framesPerSecond" 1 60
	generationUsec=$((1000000 / wholeNumber))
}

# Turn singleColor into a 256-color number
parseColor() {
	case "$singleColor" in
		'') ;; # no color specified, use random ones
		red) singleColor=196 ;;
		orange) singleColor=208 ;;
		yellow) singleColor=226 ;;
		green) singleColor=46 ;;
		cyan) singleColor=51 ;;
		blue) singleColor=33 ;;
		purple) singleColor=93 ;;
		magenta) singleColor=201 ;;
		pink) singleColor=212 ;;
		white) singleColor=231 ;;
		*)
			if [[ ! "$singleColor" =~ ^[0-9]{1,3}$ ]] || ((10#$singleColor > 255)); then
				die "--color ($singleColor) must be 0-255 or a color name (see --help)"
			fi
			singleColor=$((10#$singleColor))
			;;
	esac
}

# ------ random colors ------
# Colors 16-231 of the 256-color palette are a 6x6x6 cube of red, green and
# blue, each channel 0-5: color = 16 + 36 * red + 6 * green + blue
CUBE_START=16
CUBE_SIDE=6
CUBE_SIZE=$((CUBE_SIDE * CUBE_SIDE * CUBE_SIDE))
CHANNEL_MAX=$((CUBE_SIDE - 1))
RED_STEP=$((CUBE_SIDE * CUBE_SIDE))
GREEN_STEP=$CUBE_SIDE

# Is this red, green, blue mix (each 0-5) bright and far from gray?
isVivid() {
	local brightest=$1 dimmest=$1 channel
	for channel in "$@"; do
		if ((channel > brightest)); then brightest=$channel; fi
		if ((channel < dimmest)); then dimmest=$channel; fi
	done

	((brightest >= 4 && brightest - dimmest >= 3))
}

# Every vivid color in the cube
buildPalette() {
	local red green blue

	palette=()
	for red in 0 1 2 3 4 5; do
		for green in 0 1 2 3 4 5; do
			for blue in 0 1 2 3 4 5; do
				if isVivid "$red" "$green" "$blue"; then
					palette+=($((CUBE_START + red * RED_STEP + green * GREEN_STEP + blue)))
				fi
			done
		done
	done
}

# ------ terminal setup ------
setUpTerminal() {
	stdinIsTerminal=0
	if [[ -t 0 ]]; then
		stdinIsTerminal=1

		savedTerminalSettings="$(stty -g)"
		stty -echo -icanon	# swallow input
	fi

	trap restoreTerminal EXIT
	trap 'exit 0' INT TERM HUP

	terminalResized=1	# Force resetSimulation() on the first generation 
	trap 'terminalResized=1' WINCH

	printf '%s' "$ALT_SCREEN_ON$CURSOR_HIDE$LINE_WRAP_OFF"
}

restoreTerminal() {
	printf '%s' "$STYLE_RESET$LINE_WRAP_ON$CURSOR_SHOW$ALT_SCREEN_OFF"
	if ((stdinIsTerminal)); then
		stty "$savedTerminalSettings"
	fi
}

# ------ automaton state ------
declare -A busyCells	# "layer:cell" for every excited or recovering cell
declare -A neighboursOf	# cell -> its neighbours, filled in as cells are needed
declare -A frontCells	# "ripple:generation" -> the cells of that front
declare -A litBy	# cell -> the last ripple to excite it, only with --mix
declare -A mixedColorOf	# "ripple:cell" -> its color, for cells that were mixed
declare -A frontDrawing	# "ripple:generation" -> escape codes that draw that front
declare -A mixedColors	# "color:color" -> mixColors of the two, cached

# The front of an unblocked ripple at each age, from its origin, kept across resizes
frontShapeRows=(0)	# age -> the row offsets it has cells on
declare -A frontShapeColumns=([0:0]=' 0')	# "age:row offset" -> its column offsets
declare -A inFrontShape=([0:0:0]=1)	# "age:row offset:column offset" for each of its cells
shapedAges=0	# the last age that has its shape

# Called whenever the terminal is resized
resetSimulation() {
	columns="$(tput cols)"
	rows="$(tput lines)"

	busyCells=()
	neighboursOf=()
	frontCells=()
	frontDrawing=()
	litBy=()
	mixedColorOf=()

	activeRipples=()
	nextRippleId=0
	generation=0

	# Details of each active ripple, by ripple id
	rippleLayer=()
	rippleBirth=()	# the generation it spawned in
	rippleLifespan=()	# generations its front keeps growing, so also its radius in rows
	rippleOriginColumn=()
	rippleOriginRow=()
	rippleColor=()

	printf '%s' "$STYLE_RESET$CLEAR_SCREEN"
}

# ------ automaton rules ------
# Fill in neighboursOf for one cell. Columns reach twice as far as rows because
# terminal cells are about twice as tall as they are wide
computeNeighbours() {
	local cell="$1" list=''
	local column=$((cell % columns)) row=$((cell / columns))
	local rowOffset columnOffset neighbourRow neighbourColumn

	for rowOffset in -1 0 1; do
		for columnOffset in -2 -1 0 1 2; do
			if ((rowOffset == 0 && columnOffset == 0)); then continue; fi

			neighbourRow=$((row + rowOffset))
			neighbourColumn=$((column + columnOffset))

			if ((neighbourRow < 0 || neighbourRow >= rows)); then continue; fi
			if ((neighbourColumn < 0 || neighbourColumn >= columns)); then continue; fi

			list+=" $((neighbourRow * columns + neighbourColumn))"
		done
	done

	neighboursOf[$cell]="$list"
}

# Save a ripple's new front. Its drawing is built only once here, because it
# gets painted again every generation until the cells return to resting
recordFront() {
	local id="$1" cells="$2" cell drawing=''

	for cell in $cells; do
		drawing+="${ESC}[$((cell / columns + 1));$((cell % columns + 1))H$GLYPH_SLOT"
	done

	if ((mixRipples)); then
		for cell in $cells; do litBy[$cell]=$id; done
	fi

	frontCells[$id:$generation]="$cells"
	frontDrawing[$id:$generation]="$drawing"
}

growRipple() {
	if ((ripplesCancel)); then
		growBlockableRipple "$1"
		return
	fi

	growFreeRipple "$1"
}

# Lay the shape of the ripple's age around its origin, cut by the screen's edges
growFreeRipple() {
	local id="$1"
	local originColumn="${rippleOriginColumn[id]}" originRow="${rippleOriginRow[id]}"
	local age=$((generation - rippleBirth[id])) color="${rippleColor[id]}"
	local cells='' drawing='' mixedDrawing='' cell otherRipple otherColor
	local rowOffset row rowStart rowPosition columnOffset column

	if ((age > shapedAges)); then computeFrontShapes "$age"; fi

	for rowOffset in ${frontShapeRows[age]}; do
		row=$((originRow + rowOffset))
		if ((row < 0 || row >= rows)); then continue; fi

		rowStart=$((row * columns))
		rowPosition="${ESC}[$((row + 1));"

		for columnOffset in ${frontShapeColumns[$age:$rowOffset]}; do
			column=$((originColumn + columnOffset))
			if ((column < 0 || column >= columns)); then continue; fi

			cell=$((rowStart + column))
			cells+=" $cell"

			# Without --mix nothing is ever lit, so every cell ends here
			otherRipple="${litBy[$cell]}"
			if [[ -z "$otherRipple" ]]; then
				drawing+="$rowPosition$((column + 1))H$GLYPH_SLOT"
				continue
			fi

			# Another ripple is lighting this cell too, so it takes both colors
			otherColor="${mixedColorOf[$otherRipple:$cell]:-${rippleColor[otherRipple]}}"
			mixedColor="${mixedColors[$color:$otherColor]}"
			if [[ -z "$mixedColor" ]]; then
				mixColors "$color" "$otherColor"
				mixedColors[$color:$otherColor]=$mixedColor
			fi

			mixedColorOf[$id:$cell]=$mixedColor
			mixedDrawing+="$rowPosition$((column + 1))H$STYLE_SLOT${mixedColor}m$GLYPH_SLOT"
		done
	done

	if [[ -z "$cells" ]]; then return; fi

	if ((mixRipples)); then
		for cell in $cells; do litBy[$cell]=$id; done
	fi

	# Mixed cells come last, as each one changes the style for those after it
	frontCells[$id:$generation]="$cells"
	frontDrawing[$id:$generation]="$drawing$mixedDrawing"
}

# Grow the front shapes of ages after shapedAges up to $1 by the automaton's
# rule, on a screen without edges where the ripple is alone. This walks the
# ring of cells in reach like growBlockableRipple, in offsets from the origin
computeFrontShapes() {
	local lastAge="$1" age radius radiusSquared inner innerSquared outer
	local rowOffset rowDistanceSquared shapeRow passed
	local -A columnsOfRow	# filled in by addToFrontShape

	for ((age = shapedAges + 1; age <= lastAge; age++)); do
		columnsOfRow=()

		((radius = 2 * age, radiusSquared = radius * radius, outer = radius))
		inner=-1 innerSquared=-1
		if ((radius > 4)); then inner=$((radius - 4)) innerSquared=$(((radius - 4) * (radius - 4))); fi

		for ((rowOffset = 0; 2 * rowOffset <= radius; rowOffset++)); do
			rowDistanceSquared=$((4 * rowOffset * rowOffset))
			while ((outer * outer + rowDistanceSquared > radiusSquared)); do ((outer--)); done
			while ((inner >= 0 && inner * inner + rowDistanceSquared > innerSquared)); do ((inner--)); done

			# With none passed, the left half takes the origin's column
			passed=$((inner + 1))
			if ((inner < 0)); then passed=1; fi

			for shapeRow in $((-rowOffset)) $rowOffset; do
				addToFrontShape "$age" "$shapeRow" $((-outer)) $((-inner - 1))
				addToFrontShape "$age" "$shapeRow" "$passed" "$outer"
				if ((rowOffset == 0)); then break; fi
			done
		done

		frontShapeRows[age]="${!columnsOfRow[*]}"
		for rowOffset in "${!columnsOfRow[@]}"; do
			frontShapeColumns[$age:$rowOffset]="${columnsOfRow[$rowOffset]}"
		done

		shapedAges=$age
	done
}

# Add to the shape of age $1 the cells on row offset $2, from column offset $3
# to $4, that the rule lets fire: those resting next to the shape before it
addToFrontShape() {
	local age="$1" rowOffset="$2" lastColumn="$4" columnOffset busyAge
	local rowStep=$((($2 > 0) - ($2 < 0))) columnStep across towardRow towardColumn
	local acrossRows oneColumn twoColumns noRow

	# The neighbour toward the origin, as in growBlockableRipple
	((acrossRows = rowOffset * rowStep, oneColumn = (acrossRows + 1) / 2))
	((twoColumns = (3 * acrossRows + 1) / 2, noRow = 4 * acrossRows))
	if ((acrossRows == 0)); then oneColumn=1 twoColumns=2; fi

	for ((columnOffset = $3; columnOffset <= lastColumn; columnOffset++)); do
		# Cells of the recent fronts are still recovering
		for ((busyAge = age - trailLength + 1; busyAge < age; busyAge++)); do
			if [[ -v inFrontShape[$busyAge:$rowOffset:$columnOffset] ]]; then continue 2; fi
		done

		((
			columnStep = (columnOffset > 0) - (columnOffset < 0),
			across = columnOffset * columnStep,
			towardRow = rowOffset - (across < noRow) * rowStep,
			towardColumn = columnOffset - columnStep * ((across >= oneColumn) + (across >= twoColumns))
		))
		if [[ ! -v inFrontShape[$((age - 1)):$towardRow:$towardColumn] ]] &&
			! neighbourInFrontShape $((age - 1)) "$rowOffset" "$columnOffset"; then
			continue
		fi

		inFrontShape[$age:$rowOffset:$columnOffset]=1
		columnsOfRow[$rowOffset]+=" $columnOffset"
	done
}

# Is any neighbour of the cell at row and column offsets $2 and $3 in the shape
# of age $1?
neighbourInFrontShape() {
	local rowOffset columnOffset

	for rowOffset in $(($2 - 1)) "$2" $(($2 + 1)); do
		for columnOffset in $(($3 - 2)) $(($3 - 1)) "$3" $(($3 + 1)) $(($3 + 2)); do
			if ((rowOffset == $2 && columnOffset == $3)); then continue; fi
			if [[ -v inFrontShape[$1:$rowOffset:$columnOffset] ]]; then return 0; fi
		done
	done

	return 1
}

# Is any neighbour of cell $1 in growBlockableRipple's onFront?
neighbourOnFront() {
	local neighbour
	if [[ ! -v neighboursOf[$1] ]]; then computeNeighbours "$1"; fi

	for neighbour in ${neighboursOf[$1]}; do
		if [[ -n "${onFront[$neighbour]}" ]]; then return 0; fi
	done

	return 1
}

# Widen span $1 of growBlockableRipple's spans to take in column $2
widenSpan() {
	if [[ ! -v spanFirst[$1] ]] || (($2 < spanFirst[$1])); then spanFirst[$1]=$2; fi
	if [[ ! -v spanLast[$1] ]] || (($2 > spanLast[$1])); then spanLast[$1]=$2; fi
}

# Set nearFirst and nearLast to the columns that growBlockableRipple's spans
# cover on side $2 of row $1 and the rows around it. Fails if they cover none
nearbySpan() {
	local row="$1" side="$2" span lastSpan

	span=$((2 * (row - 1) + side))
	if ((row == 0)); then span=$((2 * row + side)); fi
	lastSpan=$((2 * (row + 1) + side))

	nearFirst=-1 nearLast=-1
	for ((; span <= lastSpan; span += 2)); do
		if [[ ! -v spanFirst[span] ]]; then continue; fi

		if ((nearLast < 0 || spanFirst[span] < nearFirst)); then nearFirst=${spanFirst[span]}; fi
		if ((spanLast[span] > nearLast)); then nearLast=${spanLast[span]}; fi
	done

	((nearLast >= 0))
}

# Excite the resting cells in the wave's reach that neighbour the last front.
# Rather than ask every neighbour of the front, walk the thin ring in reach,
# skipping where other ripples cut the front away
growBlockableRipple() {
	local id="$1"
	local layer="${rippleLayer[id]}"
	local originColumn="${rippleOriginColumn[id]}" originRow="${rippleOriginRow[id]}"
	local newFront='' cell row column
	local -A onFront	# read by neighbourOnFront too
	local -a spanFirst spanLast	# read by widenSpan and nearbySpan too

	# A span of front columns per row and side, the left side taking the origin's
	# column. Cells this close to that column neighbour both sides, so widen both
	for cell in ${frontCells[$id:$((generation - 1))]}; do
		onFront[$cell]=1

		((row = cell / columns, column = cell % columns))
		if ((column <= originColumn + 2)); then widenSpan $((2 * row)) "$column"; fi
		if ((column >= originColumn - 1)); then widenSpan $((2 * row + 1)) "$column"; fi
	done

	# The wave moves one row per generation. Distances are measured in columns,
	# where a row counts as two, and squared so that bash needs no square root
	local radius=$((2 * (generation - rippleBirth[id])))
	local radiusSquared=$((radius * radius))

	# Cells well inside the ring were already passed. Without this, a front
	# broken by another ripple curls into its own recovered interior: a spiral
	local inner=-1 innerSquared=-1
	if ((radius > 4)); then inner=$((radius - 4)) innerSquared=$(((radius - 4) * (radius - 4))); fi

	# Per row, reachable column offsets are past inner and up to outer, either side
	local outer=$radius rowOffset rowDistanceSquared otherRow
	local rowStart rowStep oneColumn twoColumns noRow
	local side columnStep first last nearFirst nearLast columnOffset towardOrigin
	for ((rowOffset = 0; 2 * rowOffset <= radius; rowOffset++)); do
		rowDistanceSquared=$((4 * rowOffset * rowOffset))
		while ((outer * outer + rowDistanceSquared > radiusSquared)); do ((outer--)); done
		while ((inner >= 0 && inner * inner + rowDistanceSquared > innerSquared)); do ((inner--)); done

		# The neighbour nearest the origin's direction is a row closer unless the
		# cell is nearly level with it, and 0, 1 or 2 columns closer the farther out
		((oneColumn = (rowOffset + 1) / 2, twoColumns = (3 * rowOffset + 1) / 2, noRow = 4 * rowOffset))
		if ((rowOffset == 0)); then oneColumn=1 twoColumns=2; fi

		# -1 is off screen, so the origin's row is visited once
		otherRow=-1
		if ((rowOffset > 0)); then otherRow=$((originRow + rowOffset)); fi

		for row in $((originRow - rowOffset)) $otherRow; do
			if ((row < 0 || row >= rows)); then continue; fi

			rowStart=$((row * columns))
			rowStep=$((columns * ((row > originRow) - (row < originRow))))

			for side in 0 1; do
				# Left of the passed cells, then right. With none passed, the left
				# half takes the origin's column
				columnStep=-1 first=$((originColumn - outer)) last=$((originColumn - inner - 1))
				if ((side == 1)); then
					columnStep=1 first=$((originColumn + inner + 1)) last=$((originColumn + outer))
				fi
				if ((side == 1 && inner < 0)); then first=$((originColumn + 1)); fi

				if ! nearbySpan "$row" "$side"; then continue; fi
				if ((first < nearFirst - 2)); then first=$((nearFirst - 2)); fi
				if ((last > nearLast + 2)); then last=$((nearLast + 2)); fi
				if ((first < 0)); then first=0; fi
				if ((last >= columns)); then last=$((columns - 1)); fi

				for ((column = first; column <= last; column++)); do
					cell=$((rowStart + column))
					if [[ -n "${busyCells[$layer:$cell]}" ]]; then continue; fi

					# That neighbour is usually on the front, so try it before the others
					((
						columnOffset = (column - originColumn) * columnStep,
						towardOrigin = cell - (columnOffset < noRow) * rowStep
							- columnStep * ((columnOffset >= oneColumn) + (columnOffset >= twoColumns))
					))
					if [[ -z "${onFront[$towardOrigin]}" ]] && ! neighbourOnFront "$cell"; then
						continue
					fi

					busyCells[$layer:$cell]=1
					newFront+=" $cell"
				done
			done
		done
	done

	# --mix can't go with --cancel, so nothing here is mixed
	if [[ -n "$newFront" ]]; then
		recordFront "$id" "$newFront"
	fi
}

# Return the cells of each ripple's oldest front to resting, and erase them
recoverOldestFronts() {
	local id key cell layer drawing

	for id in "${activeRipples[@]}"; do
		key="$id:$((generation - trailLength))"
		if [[ -z "${frontCells[$key]}" ]]; then continue; fi

		# Only blockable ripples mark their cells busy
		layer="${rippleLayer[id]}"
		if ((ripplesCancel)); then
			for cell in ${frontCells[$key]}; do
				unset "busyCells[$layer:$cell]"
			done
		fi

		forgetMixing "$id" "$key"

		# Spaces need no color, but a mixed cell's style slot must still be filled
		drawing="${frontDrawing[$key]//$STYLE_SLOT/$NORMAL_COLOR}"
		frame+="${drawing//$GLYPH_SLOT/ }"
		unset "frontCells[$key]" "frontDrawing[$key]"
	done
}

# With --mix, stop tracking a recovered front's cells
forgetMixing() {
	local id="$1" key="$2" cell
	if ((!mixRipples)); then return; fi

	for cell in ${frontCells[$key]}; do
		if [[ "${litBy[$cell]}" == "$id" ]]; then unset "litBy[$cell]"; fi
		unset "mixedColorOf[$id:$cell]"
	done
}

forgetRipple() {
	local id="$1"
	unset "rippleLayer[id]" "rippleBirth[id]" "rippleLifespan[id]"
	unset "rippleOriginColumn[id]" "rippleOriginRow[id]" "rippleColor[id]"
}

advanceGeneration() {
	local id age stillActive=()

	((generation++))
	recoverOldestFronts

	for id in "${activeRipples[@]}"; do
		age=$((generation - rippleBirth[id]))

		if ((age > rippleLifespan[id] + trailLength)); then
			forgetRipple "$id"	# it has stopped growing and its trail has faded
			continue
		fi

		stillActive+=("$id")

		if ((age <= rippleLifespan[id])); then
			growRipple "$id"
		fi
	done

	activeRipples=("${stillActive[@]}")
}

# ------ spawning ------
# Set randomNumber to a random number from 0 to $1 - 1. RANDOM only goes up to
# 32767, which is too small for microseconds or a big terminal's cell numbers
randomBelow() {
	local big=$((RANDOM * 32768 + RANDOM))
	randomNumber=$((big % $1))
}

# Set restingCell to a random resting cell on layer $1. Fails if the first few
# tries are all busy
pickRestingCell() {
	local layer="$1"
	for _ in 1 2 3 4 5; do
		randomBelow $((columns * rows))
		restingCell=$randomNumber
		if [[ -z "${busyCells[$layer:$restingCell]}" ]]; then
			return 0
		fi
	done
	return 1
}

spawnRipple() {
	if ((${#activeRipples[@]} >= maxRipples)); then return; fi

	local id=$nextRippleId
	local layer=$id
	if ((ripplesCancel)); then layer=0; fi

	if ! pickRestingCell "$layer"; then return; fi	# the screen is busy; skip this one
	local origin=$restingCell

	((nextRippleId++))
	activeRipples+=("$id")
	if ((ripplesCancel)); then busyCells[$layer:$origin]=1; fi

	rippleLayer[id]=$layer
	rippleBirth[id]=$generation
	rippleOriginColumn[id]=$((origin % columns))
	rippleOriginRow[id]=$((origin / columns))

	# Somewhere between a third of the screen's height and all of it
	local shortest=$((rows / 3))
	local lifespan=$((shortest + RANDOM % (rows - shortest + 1)))
	if ((lifespan < 8)); then lifespan=8; fi
	rippleLifespan[id]=$lifespan

	if [[ -n "$singleColor" ]]; then
		rippleColor[id]=$singleColor
	else
		rippleColor[id]=${palette[RANDOM % ${#palette[@]}]}
	fi

	recordFront "$id" "$origin"
}

spawnDueRipples() {
	local gap

	updateClock
	while ((now >= nextSpawnAt)); do
		# Skip this ripple rather than slow everything down
		if ((!tooBusyToSpawn)); then spawnRipple; fi

		# A random gap of 50-150% of the interval, which averages out to it
		randomBelow $((intervalUsec + 1))
		gap=$((intervalUsec / 2 + randomNumber))
		((nextSpawnAt += gap))

		# After a stall, don't release a burst of overdue ripples
		if ((nextSpawnAt < now)); then
			nextSpawnAt=$((now + gap))
		fi
	done
}

# ------ drawing ------
# Add every live cell to the frame, oldest first so
# that the freshest wins wherever ripples overlap
paintFrame() {
	local cellAge id drawing lifeStage fadeStep glyph style

	for ((cellAge = trailLength - 1; cellAge >= 0; cellAge--)); do
		for id in "${activeRipples[@]}"; do
			drawing="${frontDrawing[$id:$((generation - cellAge))]}"
			if [[ -z "$drawing" ]]; then continue; fi

			lifeStage=$(((generation - rippleBirth[id]) * 3 / (rippleLifespan[id] + 1)))
			if ((lifeStage > 2)); then lifeStage=2; fi	# it's past its lifespan, fading out

			fadeStep=$((cellAge * ${#stylesByCellAge[@]} / trailLength))
			glyph="${glyphsByLifeStage[lifeStage]:fadeStep:1}"
			style="${stylesByCellAge[fadeStep]}"
			drawing="${drawing//$STYLE_SLOT/$style}"
			frame+="$style${rippleColor[id]}m${drawing//$GLYPH_SLOT/$glyph}"
		done
	done
}

# Set mixedColor to two colors added together like light: their red, green
# and blue channels summed, and capped at the brightest a channel goes
mixColors() {
	local first=$(($1 - CUBE_START)) second=$(($2 - CUBE_START))

	# Colors outside the cube (0-15 and the grays) have no channels to add
	if ((first < 0 || first >= CUBE_SIZE || second < 0 || second >= CUBE_SIZE)); then
		mixedColor=$2
		return
	fi

	local red=$((first / RED_STEP + second / RED_STEP))
	local green=$((first / GREEN_STEP % CUBE_SIDE + second / GREEN_STEP % CUBE_SIDE))
	local blue=$((first % CUBE_SIDE + second % CUBE_SIDE))

	if ((red > CHANNEL_MAX)); then red=$CHANNEL_MAX; fi
	if ((green > CHANNEL_MAX)); then green=$CHANNEL_MAX; fi
	if ((blue > CHANNEL_MAX)); then blue=$CHANNEL_MAX; fi

	mixedColor=$((CUBE_START + red * RED_STEP + green * GREEN_STEP + blue))
}

# ------ timing ------
# Set now to the current time in microseconds
updateClock() {
	now="${EPOCHREALTIME/./}"
}

# Wait until a time in microseconds, while
# handling keypresses keypresses
waitUntil() {
	local deadline="$1" remaining seconds key

	while true; do
		updateClock
		remaining=$((deadline - now))
		if ((remaining < 1000)); then remaining=1000; fi
		printf -v seconds '%d.%06d' $((remaining / 1000000)) $((remaining % 1000000))

		if ((stdinIsTerminal)); then
			# Quit if q is pressed
			if read -rsn1 -t "$seconds" key && [[ "$key" == [qQ] ]]; then
				exit 0
			fi
		else
			sleep "$seconds"
		fi

		updateClock
		if ((now >= deadline)); then return; fi
	done
}

waitForNextGeneration() {
	updateClock

	# Bash can't keep up with many ripples on a big screen. Stop spawning once a
	# generation takes over half its time: the ripples out there still grow
	tooBusyToSpawn=$((now - nextGenerationAt > generationUsec / 2))

	((nextGenerationAt += generationUsec))

	# if we lagged behind, wait
	# for the next generation
	if ((nextGenerationAt < now)); then
		nextGenerationAt=$now
	fi

	waitUntil "$nextGenerationAt"
}

# ------ main ------
main() {
	parseOptions "$@"
	parseInterval
	parseNumbers
	parseColor

	if ((mixRipples && ripplesCancel)); then
		die "--mix needs ripples to pass through each other, so it can't go with --cancel"
	fi

	if [[ ! -t 1 ]]; then
		die "stdout must be a terminal"
	fi

	buildPalette
	setUpTerminal

	updateClock
	# start with a ripple rather than an empty screen
	nextGenerationAt=$now
	nextSpawnAt=$now
	tooBusyToSpawn=0

	while true; do
		if ((terminalResized)); then
			terminalResized=0
			resetSimulation
		fi

		frame=''
		advanceGeneration
		spawnDueRipples
		paintFrame
		printf '%s' "$SYNC_UPDATE_START$frame$SYNC_UPDATE_END"

		waitForNextGeneration
	done
}

main "$@"
