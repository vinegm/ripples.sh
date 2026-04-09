# ripples.sh

Ripples in your terminal (looks like fireworks aswell), grown by a cellular automaton (like Conway’s Game of Life), in pure Bash.

![demo](assets/demo.gif)

## Usage

Requires Bash 5.0 or newer and a terminal with 256 colors.

```bash
git clone https://github.com/vinegm/ripples.sh.git
cd ripples.sh
./ripples.sh
```

Press `q` or `Ctrl-C` to quit.

Options:

- `-i, --interval SECONDS` : average time between new ripples, may be fractional (default: 1)
- `-c, --cancel` : ripples cancel each other out where they meet (default: they pass through each other)
- `-m, --mix` : where ripples overlap, those cells take on both colors added together, like light, until they fade. Can't be used with `--cancel`
- `-C, --color COLOR` : draw every ripple in one color, a 256-color number (0-255) or one of `red`, `orange`, `yellow`, `green`, `cyan`, `blue`, `purple`, `magenta`, `pink`, `white`
- `-h, --help` : show the help

## How it works

Each cell is resting, excited or recovering ([Greenberg-Hastings](https://en.wikipedia.org/wiki/Excitable_medium)). An excited cell excites its resting neighbours and then recovers, so a single cell grows into an expanding ring. With `--cancel`, fronts that meet annihilate. Each cell also remembers its ripple's origin, so the rings stay round instead of growing as polygons.

## Demo

`make demo` regenerates the demo gif with [vhs](https://github.com/charmbracelet/vhs).

## License

[MIT](LICENSE)
