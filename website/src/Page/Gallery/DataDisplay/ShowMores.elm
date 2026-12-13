module Page.Gallery.DataDisplay.ShowMores exposing (Model, Msg, init, subscriptions, update, view)

{-| The show-more section: long text cut to a few lines, short text without a button,
and a block cut at a height in pixels.
-}

import Browser.Events
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.Settings as Settings
import Klar.ShowMore as ShowMore
import Klar.Text as Text
import Showcase.Config as Config
import Showcase.Doc as Doc


type alias Model =
    { notes : ShowMore.State
    , short : ShowMore.State
    , lines : ShowMore.State
    }


type Msg
    = NotesMsg ShowMore.Msg
    | ShortMsg ShowMore.Msg
    | LinesMsg ShowMore.Msg
    | Resized


init : ( Model, Cmd Msg )
init =
    let
        model =
            { notes = ShowMore.init "gallery-show-more-notes"
            , short = ShowMore.init "gallery-show-more-short"
            , lines = ShowMore.init "gallery-show-more-lines"
            }
    in
    -- The blocks measure themselves when they are drawn.
    ( model, Cmd.none )


{-| The text may wrap to more or fewer lines when the window changes size.
-}
measureAll : Model -> Cmd Msg
measureAll model =
    Cmd.batch
        [ Cmd.map NotesMsg (ShowMore.measure model.notes)
        , Cmd.map ShortMsg (ShowMore.measure model.short)
        , Cmd.map LinesMsg (ShowMore.measure model.lines)
        ]


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NotesMsg inner ->
            let
                ( notes, cmd ) =
                    ShowMore.update inner model.notes
            in
            ( { model | notes = notes }, Cmd.map NotesMsg cmd )

        ShortMsg inner ->
            let
                ( short, cmd ) =
                    ShowMore.update inner model.short
            in
            ( { model | short = short }, Cmd.map ShortMsg cmd )

        LinesMsg inner ->
            let
                ( lines, cmd ) =
                    ShowMore.update inner model.lines
            in
            ( { model | lines = lines }, Cmd.map LinesMsg cmd )

        Resized ->
            ( model, measureAll model )


subscriptions : Sub Msg
subscriptions =
    Browser.Events.onResize (\_ _ -> Resized)


view : Config.Config -> Locale -> Model -> Html Msg
view playground locale model =
    let
        settings =
            ShowMore.settings (Settings.withLocale locale Settings.default)
    in
    Doc.configuredSection playground
        [ "ShowMore" ]
        "Show more"
        "Long content cut to a few lines, with a button for the rest. The button only appears when the content is taller than the cut, which the component measures; the application measures again when the content or the width changes. The whole text stays in the page, so screen readers read it and find-in-page finds it, and the block opens by itself when find-in-page or Tab reaches the cut part."
        [ Doc.configuredExample playground
            [ "ShowMore" ]
            { title = "Notes on an order"
            , description = Just "Cut after three lines, with a fade at the cut edge. Press Ctrl+F and search for “pallet”: the block opens."
            , code = Just """-- init (the block measures itself when it is drawn)
notes = ShowMore.init "order-notes"

-- update
NotesMsg m ->
    let
        ( notes, cmd ) =
            ShowMore.update m model.notes
    in
    ( { model | notes = notes }, Cmd.map NotesMsg cmd )

Resized ->
    ( model, Cmd.map NotesMsg (ShowMore.measure model.notes) )

-- subscriptions
Browser.Events.onResize (\\_ _ -> Resized)

-- view
ShowMore.view NotesMsg
    [ ShowMore.lines 3, ShowMore.settings model.settings ]
    model.notes
    [ Text.paragraph order.notes ]"""
            }
            (Layout.stack [ Layout.width 520 ]
                [ Html.map NotesMsg
                    (ShowMore.view identity
                        [ ShowMore.lines 3, settings ]
                        model.notes
                        [ Text.paragraph deliveryNotes ]
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "ShowMore" ]
            { title = "Short content, and a cut in pixels"
            , description = Just "Content that fits gets no button and no fade. maxHeight cuts content that is not plain text, such as a list, at a height in pixels; moreLabel and lessLabel say what opens."
            , code = Just """ShowMore.view ShortMsg [] model.short [ Text.paragraph "Leave at reception." ]

ShowMore.view LinesMsg
    [ ShowMore.maxHeight 96, ShowMore.moreLabel "Show all 8 lines", ShowMore.lessLabel "Show fewer lines" ]
    model.lines
    [ linesList ]"""
            }
            (Layout.row [ Layout.gap 8, Layout.wrap, Layout.alignStart ]
                [ Layout.stack [ Layout.width 240 ]
                    [ Html.map ShortMsg
                        (ShowMore.view identity [ settings ] model.short [ Text.paragraph "Leave at reception." ])
                    ]
                , Layout.stack [ Layout.width 280 ]
                    [ Html.map LinesMsg
                        (ShowMore.view identity
                            [ ShowMore.maxHeight 96, ShowMore.moreLabel "Show all 8 lines", ShowMore.lessLabel "Show fewer lines", settings ]
                            model.lines
                            [ Html.ul []
                                (List.map (\line -> Html.li [] [ Html.text line ])
                                    [ "Office chair, black: 4"
                                    , "Standing desk, oak: 2"
                                    , "Monitor arm, double: 4"
                                    , "Desk lamp, LED: 6"
                                    , "Cable tray: 8"
                                    , "Footrest: 3"
                                    , "Whiteboard, 120 cm: 1"
                                    , "Pallet wrap, 50 cm: 2"
                                    ]
                                )
                            ]
                        )
                    ]
                ]
            )
        ]


deliveryNotes : String
deliveryNotes =
    "Deliver to the loading dock at the back of the warehouse, not to the shop front: the street is closed to trucks before 10:00. Ring the bell at gate 3 and ask for the shift lead. The goods are on two pallets; keep the pallet with the glass shelves upright and do not stack anything on it. If nobody answers, call the number on the order and wait at least fifteen minutes before you leave. A signed copy of the delivery note goes back with the driver, and a photo of the pallets in the dock is attached to the order the same day."
