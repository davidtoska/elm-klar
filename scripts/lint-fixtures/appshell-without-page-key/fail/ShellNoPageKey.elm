module ShellNoPageKey exposing (view)

import Klar.AppShell as AppShell


view model =
    AppShell.view
        [ AppShell.state ShellMsg model.shell
        , AppShell.settings model.settings
        ]
        []
