# trace-it 0.2.0 · Linux x86-64 package

This package targets Zig 0.16.0 and includes source, tests, benchmarks,
documentation and the existing static layered SVG example. The original
flat tracing defaults are unchanged. New opt-in APIs include
[palette discovery](palette.md), [antialias recovery](sampling.md),
[appearance and opacity](appearance.md), [regional segmentation](segmentation.md)
and [Relief geometry](relief.md).

From the directory containing the archive and SHA256SUMS, run

```sh
sha256sum -c SHA256SUMS
tar -xzf trace-it-0.2.0-linux-x86_64.tar.gz
cd trace-it-0.2.0-linux-x86_64
./bin/trace-it-example > layers.svg
zig build test
zig build segmentation -- 64
```

The executable takes no input and writes the embedded scene to stdout.
For your own artwork, supply decoded RGB8 pixels through the library.
Use the [README](../README.md) offline module setup with this source
directory. The default tests and segmentation run without fetching
dependencies. Enabling `-Drelief=true` requests the pinned Relief package
unless already cached. The package includes no trained models.
The T8 SVG preview uses representative flat colors. The fitted gradients
remain available through the library.

To rebuild the example, use
`zig build install-example -Doptimize=ReleaseSafe -Dtarget=x86_64-linux-musl -Dcpu=baseline`.
Compare its output against the packaged example. The reference SVG SHA-256 is
`10661e80590b7af9c5d2cd859f23db047e9b7d097f4b6680e496936dd543130a`.
