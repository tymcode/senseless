// Builds the shared senseless C sources in place for the Swift package.
// Bit-exact float results across architectures (validated against Sensel's binary).
#pragma clang fp contract(off)
#include "../../../lib/sensel/src/sensel_decompress.c"
