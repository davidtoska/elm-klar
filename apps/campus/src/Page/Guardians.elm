module Page.Guardians exposing (Model, Msg, enter, init, update, view)

{-| Screen 6, the list: every guardian the person may read, with the email and the number of
children, searchable and sortable by name or children. The list's query is kept in the address
(`/guardians?sort=children&page=2`). Nothing is asked until `enter`.
-}

import Api
import Api.Guardians exposing (GuardianRow)
import Context exposing (Context)
import Copy
import Html exposing (Html)
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money
import Klar.ServerList as ServerList
import Klar.Settings as Settings
import Klar.Table as Table
import Page.ListKit as ListKit
import Route
import Ui exposing (Effect(..))


type alias Model =
    { list : ServerList.State Int GuardianRow
    , asked : Bool
    }


type Msg
    = ListMsg (ServerList.Msg GuardianRow)
    | Answered ServerList.Request (Result Api.Failure (ServerList.Answer GuardianRow))


init : Model
init =
    { list = (ServerList.init "guardians" []).state, asked = False }


{-| The route was entered, or its address changed: put the list where the address says.
-}
enter : Context -> String -> Model -> ( Model, Cmd Msg, Effect )
enter context query model =
    let
        step =
            ServerList.fromQueryString query model.list
    in
    follow context
        model
        (if List.isEmpty step.requests && not model.asked then
            ServerList.refresh model.list

         else
            step
        )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, Effect )
update context msg model =
    case msg of
        ListMsg inner ->
            follow context model (ServerList.update inner model.list)

        Answered request result ->
            case ListKit.answered request result model.list of
                Just step ->
                    follow context model step

                Nothing ->
                    ( model, Cmd.none, Unauthorized )


follow : Context -> Model -> ServerList.Step Int GuardianRow -> ( Model, Cmd Msg, Effect )
follow context model step =
    let
        ( state, cmd, effect ) =
            ListKit.follow
                { language = Context.language context.settings
                , path = "guardians"
                , route = Route.Guardians
                , params = []
                , decoder = Api.Guardians.guardianRowDecoder
                , toList = ListMsg
                , toAnswer = Answered
                }
                step
    in
    ( { model | list = state, asked = model.asked || not (List.isEmpty step.requests) }, cmd, effect )


text : Locale -> String -> String -> String
text locale nb en =
    Locale.pick locale { nb = nb, en = en }


columns : Settings.Settings -> Locale -> Bool -> List (Table.Column GuardianRow Msg)
columns settings locale fees =
    [ Table.text (Table.columnId "name")
        (text locale "Navn" "Name")
        (\g -> g.lastName ++ ", " ++ g.firstName)
        [ Table.minWidth 220, Table.cell (\g -> ListKit.link settings (Route.GuardianDetail g.id) (g.lastName ++ ", " ++ g.firstName)) ]
    , Table.text (Table.columnId "email") (text locale "E-post" "Email") .email [ Table.minWidth 240, Table.unsortable ]
    , Table.int (Table.columnId "children") (text locale "Barn" "Children") .children [ Table.alignRight, Table.width 110 ]
    ]
        ++ (if fees then
                -- a guardian can owe in two currencies: they stand beside each other, never added
                [ Table.text (Table.columnId "openBalance") (text locale "Åpent" "Open") (.openBalance >> List.map (Money.toString locale) >> String.join ", ") [ Table.alignRight, Table.width 210, Table.unsortable ] ]

            else
                []
           )


view : Context -> Model -> Html Msg
view context model =
    let
        settings =
            context.settings

        locale =
            Settings.locale settings
    in
    ListKit.frame
        { title = Copy.guardians locale
        , intro = text locale "Foresatte og barna deres. Søk og åpne en foresatt." "Guardians and their children. Search and open a guardian."
        , actions = []
        }
        (ServerList.viewTable ListMsg
            [ Table.ariaLabel (text locale "Foresattliste" "Guardian list")
            , Table.settings settings
            , Table.columns (columns settings locale (Context.can context "fees.read"))
            , Table.rowId Ids.int .id
            , Table.searchable
            , Table.searchPlaceholder (text locale "Søk etter navn eller e-post" "Search by name or email")
            , Table.pageSizes [ 25, 50, 100 ]
            , Table.sortableColumns (List.map Table.columnId [ "name", "children" ])
            , Table.emptyState [ EmptyState.title (text locale "Ingen foresatte funnet" "No guardians found") ]
            ]
            model.list
        )
