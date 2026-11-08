# Standalone applications

All applications in this directory must use Elm clients, Go HTTP servers and SQL
persistence with SQLite. Node.js is build and test tooling, never an application
server. Keep each application independently runnable.

Consume Klar through `../AI.md` and the generated references in `../ai/`.
Do not import `Klar.Internal.*`. An application experiment must document its
verified boundaries and findings, including application workarounds, in its own
directory. Do not fix the library while measuring the consumer experience.
