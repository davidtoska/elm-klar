module Page.Portal exposing (Model, Msg, init, update, view)

{-| The guardian's home: one card per child with year and group. The child page, the timetable,
grades and absence come with the portal slice (S20).
-}

import Api
import Api.People exposing (Child)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.CardList as CardList
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Text as Text
import Ui exposing (Effect(..))


type alias Model =
    { children : Remote (List Child) }


type Msg
    = Got (Result Api.Failure (List Child))
    | Reload


init : Context -> ( Model, Cmd Msg )
init context =
    ( { children = Remote.Loading }, load context )


load : Context -> Cmd Msg
load context =
    Ui.get context.settings "/api/portal/children" Api.People.childrenDecoder Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        Got result ->
            let
                ( children, effect ) =
                    Ui.settle model.children result
            in
            ( { model | children = children }, Cmd.none, effect )

        Reload ->
            ( { model | children = Remote.refresh model.children }, load context, NoEffect )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader { title = Copy.portalHome locale, subtitle = People.portalIntro locale, back = Nothing, actions = [], badges = [] }
        , Layout.stack [ Layout.gap 2 ]
            [ Text.heading (People.childrenIntro locale)
            , case model.children of
                Remote.Loaded [] ->
                    Text.secondary (People.noChildren locale)

                _ ->
                    CardList.view
                        [ CardList.id "portal-children"
                        , CardList.onRetry Reload
                        , CardList.settings settings
                        ]
                        { label = People.childrenIntro locale
                        , items = model.children
                        , ids = Ids.int
                        , id = .id
                        , title = \c -> c.firstName ++ " " ++ c.lastName
                        , fields =
                            [ CardList.field (People.yearLabel locale) (\c -> Html.text (People.yearShort locale c.yearLevel))
                            , CardList.field (People.groupLabel locale) (\c -> Html.text c.group)
                            , CardList.field (People.number locale) (\c -> Html.text c.number)
                            ]
                        }
            ]
        ]
