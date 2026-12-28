module FileDropAuditTest exposing (suite)

{-| Audit 17: the zone says in words that files are over it (not colour alone),
and the counts in its messages follow the locale's digit grouping.
-}

import Expect
import Json.Encode as Encode
import Klar.FileDrop as FileDrop
import Klar.Format as Format
import Klar.Locale as Locale
import Klar.Settings as Settings
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type Msg
    = Files FileDrop.Msg


dragEnter : FileDrop.State -> Result String FileDrop.State
dragEnter state =
    FileDrop.view Files [] state
        |> Query.fromHtml
        |> Query.find [ Selector.class "klar-filedrop__zone" ]
        |> Event.simulate (Event.custom "dragenter" (Encode.object [ ( "dataTransfer", Encode.object [ ( "types", Encode.list Encode.string [ "Files" ] ) ] ) ]))
        |> Event.toResult
        |> Result.map (\(Files inner) -> Tuple.first (FileDrop.update inner state))


suite : Test
suite =
    describe "FileDrop audit"
        [ test "while files are over the zone the title says to drop them" <|
            \_ ->
                case dragEnter (FileDrop.init "f") of
                    Ok state ->
                        FileDrop.view Files [ FileDrop.multiple ] state
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.has [ Selector.text "Drop to add files" ]
                                , Query.hasNot [ Selector.text "Drag and drop files here" ]
                                ]

                    Err message ->
                        Expect.fail message
        , test "the Norwegian drag-over title is Norwegian" <|
            \_ ->
                case dragEnter (FileDrop.init "f") of
                    Ok state ->
                        FileDrop.view Files [ FileDrop.multiple, FileDrop.settings (Settings.withLocale Locale.nb Settings.default) ] state
                            |> Query.fromHtml
                            |> Query.has [ Selector.text "Slipp for å legge til filer" ]

                    Err message ->
                        Expect.fail message
        , test "at rest the title invites a drop" <|
            \_ ->
                FileDrop.view Files [ FileDrop.multiple ] (FileDrop.init "f")
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Drag and drop files here" ]
        , test "a limit of a thousand files is grouped by locale" <|
            \_ ->
                FileDrop.view Files [ FileDrop.maxFiles 1000, FileDrop.settings (Settings.withLocale Locale.nb Settings.default) ] (FileDrop.init "f")
                    |> Query.fromHtml
                    |> Query.has [ Selector.text ("Opptil " ++ Format.int Locale.nb 1000 ++ " filer") ]
        ]
