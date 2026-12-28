// The elm-format executable for this platform, taken from the platform package npm installed.
//
// Do not call node_modules/elm-format/binary.js: on Linux and macOS it hard-links the binary
// over its own launcher through a `.tmp` file, and renaming a file onto another link of the
// same file does nothing, so the `.tmp` file stays and the second call in one checkout fails
// with EEXIST (and exits the process). CI runs elm-format several times in a row.
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);

export function elmFormatBinary() {
  const name = process.platform === 'win32' ? 'elm-format.exe' : 'elm-format';
  return require.resolve(`@avh4/elm-format-${process.platform}-${process.arch}/${name}`);
}
