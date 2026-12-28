// The elm executable for this platform, taken from the platform package npm installed.
//
// Do not call node_modules/elm/binary.js: on Linux and macOS it hard-links the binary over
// its own launcher through a `.tmp` file, and renaming a file onto another link of the same
// file does nothing, so the `.tmp` file stays and the next call in the same checkout fails
// with EEXIST (and exits the process). See ./elm-format.mjs for the same fault in elm-format.
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);

export function elmBinary() {
  const name = process.platform === 'win32' ? 'elm.exe' : 'elm';
  return require.resolve(`@elm_binaries/${process.platform}_${process.arch}/${name}`);
}
