module Page.Start exposing (Model, Msg, init, update, view)

{-| The start page: three tiles, each with its own request and its own retry, and for a
teacher their sections of the current term. Made fresh every time the route is entered.
-}

import Api
import Api.Json
import Api.People exposing (SectionRow)
import Context exposing (Context)
import Copy
import Copy.People as People
import Html exposing (Html)
import Klar.Card as Card
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Remote as Remote exposing (Remote)
import Klar.Settings as Settings
import Klar.Stat as Stat
import Klar.Text as Text
import Route
import Ui exposing (Effect(..))


type alias Model =
    { students : Remote Int
    , sections : Remote Int
    , full : Remote Int
    , mine : Remote (List SectionRow)
    }


type Tile
    = Students
    | Sections
    | Full


type Msg
    = GotTile Tile (Result Api.Failure Int)
    | GotMine (Result Api.Failure (List SectionRow))
    | Retry Tile
    | RetryMine
    | Open Route.Route


init : Context -> ( Model, Cmd Msg )
init context =
    ( { students = Remote.Loading
      , sections = Remote.Loading
      , full = Remote.Loading
      , mine = mineStart context
      }
    , Cmd.batch
        [ tileCmd context Students
        , tileCmd context Sections
        , tileCmd context Full
        , mineCmd context
        ]
    )


mineStart : Context -> Remote (List SectionRow)
mineStart context =
    case context.staffId of
        Just _ ->
            if context.role == "teacher" then
                Remote.Loading

            else
                Remote.NotAsked

        Nothing ->
            Remote.NotAsked


tileName : Tile -> String
tileName tile =
    case tile of
        Students ->
            "students"

        Sections ->
            "sections"

        Full ->
            "sectionsFull"


tileCmd : Context -> Tile -> Cmd Msg
tileCmd context tile =
    Ui.get context.settings ("/api/dashboard/" ++ tileName tile) Api.People.tileDecoder (GotTile tile)


mineCmd : Context -> Cmd Msg
mineCmd context =
    case ( context.role, context.staffId ) of
        ( "teacher", Just staff ) ->
            Ui.get context.settings
                ("/api/sections?pageSize=50&sort=name&teacher=" ++ String.fromInt staff)
                (Api.Json.listDecoder Api.People.sectionRowDecoder)
                GotMine

        _ ->
            Cmd.none


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        GotTile tile result ->
            case tile of
                Students ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.students result
                    in
                    ( { model | students = remote }, Cmd.none, effect )

                Sections ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.sections result
                    in
                    ( { model | sections = remote }, Cmd.none, effect )

                Full ->
                    let
                        ( remote, effect ) =
                            Ui.settle model.full result
                    in
                    ( { model | full = remote }, Cmd.none, effect )

        GotMine result ->
            let
                ( remote, effect ) =
                    Ui.settle model.mine result
            in
            ( { model | mine = remote }, Cmd.none, effect )

        Retry tile ->
            case tile of
                Students ->
                    ( { model | students = Remote.refresh model.students }, tileCmd context tile, NoEffect )

                Sections ->
                    ( { model | sections = Remote.refresh model.sections }, tileCmd context tile, NoEffect )

                Full ->
                    ( { model | full = Remote.refresh model.full }, tileCmd context tile, NoEffect )

        RetryMine ->
            ( { model | mine = Remote.refresh model.mine }, mineCmd context, NoEffect )

        Open route ->
            ( model, Cmd.none, GoTo (Route.href route) )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings

        tile label tileKey remote id target =
            Stat.view
                ([ Stat.label label
                 , Stat.id id
                 , Stat.onRetry (Retry tileKey)
                 , Stat.remote remote (\n -> [ Stat.int n ])
                 , Stat.settings settings
                 ]
                    ++ (case target of
                            Just route ->
                                [ Stat.onClick (Open route) ]

                            Nothing ->
                                []
                       )
                )
    in
    Layout.stack [ Layout.gap 4 ]
        [ Ui.pageHeader
            { title = Copy.start locale
            , subtitle = People.startIntro locale (Ui.todayLine settings)
            , back = Nothing
            , actions = []
            , badges = []
            }
        , Layout.grid [ Layout.minColumn 220, Layout.gap 4 ]
            [ tile (People.tileStudents locale) Students model.students "tile-students" (Just Route.Students)
            , tile (People.tileSections locale) Sections model.sections "tile-sections" Nothing
            , tile (People.tileSectionsFull locale) Full model.full "tile-full" Nothing
            ]
        , mineCard context model
        , Card.view [ Card.title (People.waitingForYou locale), Card.headingLevel 2 ]
            [ Text.secondary (People.waitingNothing locale) ]
        ]


mineCard : Context -> Model -> Html Msg
mineCard context model =
    let
        locale =
            Settings.locale context.settings
    in
    if context.role /= "teacher" then
        Html.text ""

    else
        Card.view [ Card.title (People.teacherSections locale), Card.headingLevel 2 ]
            [ ListItem.viewRemote
                [ ListItem.ariaLabel (People.teacherSections locale)
                , ListItem.listId "my-sections"
                , ListItem.onRetry RetryMine
                , ListItem.settings context.settings
                ]
                (Remote.map
                    (List.map
                        (\s ->
                            ( String.fromInt s.id
                            , ListItem.view
                                [ ListItem.secondary (s.courseTitle ++ " · " ++ s.room)
                                , ListItem.meta (String.fromInt s.enrolled ++ "/" ++ String.fromInt s.capacity)
                                ]
                                s.name
                            )
                        )
                    )
                    model.mine
                )
            ]
