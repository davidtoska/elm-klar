module Page.Triage.Suggestions exposing (view)

{-| The possible duplicates of the issue in triage, each with the button that closes the issue as one.
-}

import Api exposing (Issue)
import Context exposing (Context)
import Copy
import Copy.Discussion as D
import Copy.Triage as T
import Html exposing (Html)
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as KText


view : Context -> { busy : Bool, onClose : String -> msg } -> Remote (List Issue) -> Html msg
view ctx options suggested =
    let
        l =
            Settings.locale ctx.settings
    in
    Layout.stack [ Layout.gap 2 ]
        [ KText.headingAt 3 (T.duplicatesTitle l)
        , case Remote.toMaybe suggested of
            Just [] ->
                KText.muted (T.noDuplicates l)

            Just found ->
                ListItem.viewRemote [ ListItem.ariaLabel (T.duplicatesTitle l), ListItem.settings ctx.settings ]
                    (Remote.Loaded
                        (List.map
                            (\other ->
                                ( other.key
                                , ListItem.view
                                    [ ListItem.leading (Html.text other.key)
                                    , ListItem.secondary
                                        (other.statusName
                                            ++ " · "
                                            ++ (if other.assigneeId == Nothing then
                                                    Copy.unassigned l

                                                else
                                                    other.assigneeName
                                               )
                                        )
                                    , ListItem.trailing
                                        [ Button.view
                                            [ Button.id ("triage-same-" ++ String.fromInt other.id)
                                            , Button.small
                                            , Button.ariaDisabled options.busy
                                            , Button.onClick (options.onClose other.key)
                                            , Button.ariaLabel (T.closeAs l other.key)
                                            , Button.settings ctx.settings
                                            ]
                                            (D.closeAsDuplicate l)
                                        ]
                                    ]
                                    other.title
                                )
                            )
                            found
                        )
                    )

            Nothing ->
                if Remote.isFailed suggested then
                    KText.muted (T.failed l)

                else
                    ListItem.viewRemote [ ListItem.settings ctx.settings ] (Remote.Loading |> Remote.map (\() -> []))
        ]
