module Page.Search exposing (Model, Msg, init, update, view)

{-| Search (screen 34): people, departments and leave requests for a text, at most ten of
each kind, from `GET /api/search`. The text is in the address (`/search?q=nygaard`), so a
link, Back and a reload bring the same search back.
-}

import Api exposing (Failure)
import Api.Employee exposing (Employee)
import Api.Home as Home exposing (SearchResult)
import Context exposing (Context, Out(..))
import Copy.Leave as C
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Text as Text
import Route
import Ui
import Ui.Document
import Url


type alias Model =
    { input : SearchInput.State
    , asked : String
    , result : Remote SearchResult
    }


type Msg
    = InputMsg SearchInput.Msg
    | Got String (Result Failure SearchResult)
    | Retry


{-| The text of `q=` in an address query.
-}
textOf : String -> String
textOf query =
    String.split "&" query
        |> List.filterMap
            (\pair ->
                case String.split "=" pair of
                    "q" :: rest ->
                        String.join "=" rest |> String.replace "+" " " |> Url.percentDecode

                    _ ->
                        Nothing
            )
        |> List.head
        |> Maybe.withDefault ""


init : Context -> String -> ( Model, Cmd Msg )
init ctx query =
    let
        text =
            String.trim (textOf query)
    in
    ( { input = SearchInput.init "search-page" |> SearchInput.setValue text
      , asked = text
      , result =
            if text == "" then
                Remote.NotAsked

            else
                Remote.Loading
      }
    , ask ctx text
    )


ask : Context -> String -> Cmd Msg
ask ctx text =
    if text == "" then
        Cmd.none

    else
        Home.search (Ui.lang ctx) text Got


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    case msg of
        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner model.input

                text =
                    SearchInput.committed input
            in
            if text /= model.asked then
                ( { model | input = input, asked = text, result = startAsking text model.result }
                , Cmd.batch [ Cmd.map InputMsg cmd, ask ctx text ]
                , [ ReplaceQuery (queryFor text) ]
                )

            else
                ( { model | input = input }, Cmd.map InputMsg cmd, [] )

        Got text result ->
            if text == model.asked then
                ( { model | result = Ui.settle model.result result }, Cmd.none, onlyIf (Ui.expired result) SessionEnded )

            else
                ( model, Cmd.none, [] )

        Retry ->
            ( { model | result = Remote.refresh model.result }, ask ctx model.asked, [] )


startAsking : String -> Remote a -> Remote a
startAsking text old =
    if text == "" then
        Remote.NotAsked

    else
        case old of
            Remote.NotAsked ->
                Remote.Loading

            other ->
                Remote.refresh other


onlyIf : Bool -> a -> List a
onlyIf condition value =
    if condition then
        [ value ]

    else
        []


queryFor : String -> String
queryFor text =
    if text == "" then
        ""

    else
        "q=" ++ Url.percentEncode text


view : Context -> Model -> Html Msg
view ctx model =
    let
        t =
            Ui.pick ctx
    in
    Layout.stack [ Layout.gap 6 ]
        [ PageHeader.view [ PageHeader.title (t "Søk" "Search") ]
        , SearchInput.view InputMsg
            [ SearchInput.ariaLabel (t "Søk etter ansatte, avdelinger og fravær" "Search people, departments and leave")
            , SearchInput.placeholder (t "Søk etter ansatte, avdelinger og fravær" "Search people, departments and leave")
            , SearchInput.busy (Remote.isLoading model.result)
            , SearchInput.settings ctx.settings
            ]
            model.input
        , if model.asked == "" then
            EmptyState.view
                [ EmptyState.icon Icon.search
                , EmptyState.title (t "Skriv for å søke" "Type to search")
                , EmptyState.description (t "Du kan søke på navn, e-post, ansattnummer og avdeling." "You can search by name, email, employee number and department.")
                , EmptyState.settings ctx.settings
                ]

          else
            Layout.stack [ Layout.gap 4 ]
                (RemoteView.view [ RemoteView.id "search-results", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                    model.result
                    (results ctx model.asked)
                )
        ]


results : Context -> String -> SearchResult -> List (Html Msg)
results ctx text found =
    let
        t =
            Ui.pick ctx

        lang =
            Ui.lang ctx

        person : Employee -> Html Msg
        person e =
            ListItem.view
                [ ListItem.highlight text
                , ListItem.avatar (e.firstName ++ " " ++ e.lastName)
                , ListItem.href (Route.href (Route.Employee e.id))
                , ListItem.secondary (e.title ++ ", " ++ e.departmentName)
                ]
                (e.firstName ++ " " ++ e.lastName)

        department d =
            ListItem.view
                [ ListItem.highlight text
                , ListItem.icon Icon.building
                , ListItem.href (Route.href (Route.Department d.id))
                , ListItem.secondary (t "Leder: " "Head: " ++ d.headName)
                ]
                d.name

        leave l =
            ListItem.view
                [ ListItem.highlight text
                , ListItem.icon Icon.calendar
                , ListItem.href (Route.href (Route.LeaveRequest l.id))
                , ListItem.secondary (C.kindName lang l.kind ++ ", " ++ C.dateRange lang l.startDate l.endDate ++ " (" ++ C.statusLabel lang l.status ++ ")")
                ]
                l.employeeName

        document d =
            ListItem.view
                [ ListItem.highlight text
                , ListItem.icon Icon.file
                , ListItem.href (Route.href (Route.EmployeeDocuments d.employeeId))
                , ListItem.secondary (d.employeeName ++ ", " ++ Ui.Document.categoryLabel lang d.category)
                ]
                d.title

        group id title rows =
            if List.isEmpty rows then
                []

            else
                [ Card.view [ Card.id id, Card.title (title ++ " (" ++ String.fromInt (List.length rows) ++ ")") ]
                    [ ListItem.list [ ListItem.ariaLabel title, ListItem.undivided ] rows ]
                ]
    in
    if List.isEmpty found.people && List.isEmpty found.departments && List.isEmpty found.leave && List.isEmpty found.documents then
        [ EmptyState.view
            [ EmptyState.icon Icon.search
            , EmptyState.title (t "Ingen treff" "No results")
            , EmptyState.description (t "Prøv et annet navn eller nummer." "Try another name or number.")
            , EmptyState.settings ctx.settings
            ]
        , Text.muted text
        ]

    else
        group "results-people" (t "Ansatte" "People") (List.map person found.people)
            ++ group "results-departments" (t "Avdelinger" "Departments") (List.map department found.departments)
            ++ group "results-leave" (t "Fraværssøknader" "Leave requests") (List.map leave found.leave)
            ++ group "results-documents" (t "Dokumenter" "Documents") (List.map document found.documents)
