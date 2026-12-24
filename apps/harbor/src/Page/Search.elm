module Page.Search exposing (Model, Msg, Out(..), enter, init, update, view)

{-| Screen 32, Search (H24): what the palette finds, on a page of its own: a tab per kind with the
number there are, the first eight of each, and the kind's own list for the rest. The text is in
the address.
-}

import Api exposing (Failure)
import Api.Search exposing (Group, Hit)
import Context exposing (Context)
import Copy
import Copy.Find as T
import Copy.Status as Status
import Html exposing (Html)
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.EmptyState as EmptyState
import Klar.Icon as Icon
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.ListItem as ListItem
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.SearchInput as SearchInput
import Klar.Tabs as Tabs
import Narrowed
import Route
import Ui
import Url.Builder


type alias Model =
    { input : SearchInput.State, text : String, groups : Remote (List Group), tabs : Tabs.State String }


type Msg
    = InputMsg SearchInput.Msg
    | Found String (Result Failure (List Group))
    | TabMsg (Tabs.Msg String)
    | Retry


type Out
    = Stay
    | Query String
    | SignedOut Failure


init : Model
init =
    { input = SearchInput.init "search-all", text = "", groups = Remote.NotAsked, tabs = Tabs.init "search-tabs" "" }


{-| The text of the address is the search; what is typed goes to the address first.
-}
enter : (String -> String) -> String -> Model -> ( Model, Cmd Msg )
enter scope query model =
    let
        text =
            Narrowed.hidden (String.replace "+" "%20" query) |> List.filter (\( name, _ ) -> name == "q") |> List.head |> Maybe.map Tuple.second |> Maybe.withDefault ""

        input =
            if String.trim (SearchInput.committed model.input) == text then
                model.input

            else
                SearchInput.setValue text model.input
    in
    ask scope
        { model
            | input = input
            , text = text
            , groups =
                if text == model.text then
                    model.groups

                else
                    Remote.NotAsked
        }


ask : (String -> String) -> Model -> ( Model, Cmd Msg )
ask scope model =
    if String.length model.text < 2 then
        ( { model | groups = Remote.NotAsked }, Cmd.none )

    else
        ( { model | groups = Remote.refresh model.groups }, Api.Search.search scope model.text (Found model.text) )


update : (String -> String) -> Msg -> Model -> ( Model, Cmd Msg, Out )
update scope msg model =
    case msg of
        InputMsg inner ->
            let
                ( input, cmd ) =
                    SearchInput.update inner model.input

                typed =
                    String.trim (SearchInput.committed input)
            in
            ( { model | input = input }
            , Cmd.map InputMsg cmd
            , if typed == String.trim (SearchInput.committed model.input) || typed == model.text then
                Stay

              else if typed == "" then
                Query ""

              else
                Query (String.dropLeft 1 (Url.Builder.toQuery [ Url.Builder.string "q" typed ]))
            )

        Found text result ->
            if text /= model.text then
                ( model, Cmd.none, Stay )

            else
                case result of
                    Err failure ->
                        if failure.status == 401 then
                            ( model, Cmd.none, SignedOut failure )

                        else
                            ( { model | groups = Remote.settle model.groups (Err (Api.failureProblem failure)) }, Cmd.none, Stay )

                    Ok groups ->
                        ( { model | groups = Remote.Loaded groups, tabs = keepTab groups model.tabs }, Cmd.none, Stay )

        TabMsg inner ->
            Tabs.update inner model.tabs |> (\( tabs, cmd ) -> ( { model | tabs = tabs }, Cmd.map TabMsg cmd, Stay ))

        Retry ->
            ask scope model |> (\( asked, cmd ) -> ( asked, cmd, Stay ))


{-| The chosen kind stays while it has hits; else the first kind that has.
-}
keepTab : List Group -> Tabs.State String -> Tabs.State String
keepTab groups tabs =
    case List.map .kind groups of
        first :: rest ->
            if List.member (Tabs.active tabs) (first :: rest) then
                tabs

            else
                Tabs.setActive first tabs

        [] ->
            tabs


view : Context -> (String -> String -> String) -> Model -> Html Msg
view ctx href model =
    let
        locale =
            ctx.locale
    in
    Layout.stack [ Layout.gap 5 ]
        ([ PageHeader.view [ PageHeader.title (Copy.kind locale "search"), PageHeader.subtitle (T.intro locale) ]
         , Card.view []
            [ SearchInput.view InputMsg
                [ SearchInput.label (T.searchLabel locale)
                , SearchInput.hint (T.hint locale)
                , SearchInput.busy (Remote.isLoading model.groups)
                , SearchInput.settings ctx.settings
                ]
                model.input
            ]
         ]
            ++ (if String.length model.text < 2 then
                    [ EmptyState.view [ EmptyState.icon Icon.search, EmptyState.title (T.emptySearch locale), EmptyState.description (T.shortHint locale), EmptyState.settings ctx.settings ] ]

                else
                    RemoteView.view [ RemoteView.id "search-results", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] model.groups (results ctx href model)
               )
        )


results : Context -> (String -> String -> String) -> Model -> List Group -> List (Html Msg)
results ctx href model groups =
    if List.isEmpty groups then
        [ EmptyState.view [ EmptyState.icon Icon.search, EmptyState.title (T.noHits ctx.locale model.text), EmptyState.description (T.hint ctx.locale), EmptyState.settings ctx.settings ] ]

    else
        [ Tabs.view TabMsg
            [ Tabs.ariaLabel (T.results ctx.locale)
            , Tabs.tabs
                (List.map
                    (\group ->
                        Tabs.tab group.kind (Copy.kind ctx.locale group.kind)
                            |> Tabs.withCount group.total
                            |> Tabs.withPanel (\() -> panel ctx href model.text group)
                    )
                    groups
                )
            , Tabs.settings ctx.settings
            ]
            model.tabs
        ]


panel : Context -> (String -> String -> String) -> String -> Group -> Html Msg
panel ctx href text group =
    let
        name =
            Copy.kind ctx.locale group.kind
    in
    Card.view []
        [ Layout.stack [ Layout.gap 4 ]
            (ListItem.keyedList [ ListItem.ariaLabel name ] (List.map (\hit -> ( hit.id, row ctx href text hit )) group.items)
                :: (if group.total > List.length group.items && ctx.user.actor.role /= "customer" then
                        [ Layout.row []
                            [ Button.view
                                [ Button.secondary
                                , Button.id ("search-all-" ++ group.kind)
                                , Button.href (Link.internal (Route.listHref ctx.user.actor.org group.kind (String.dropLeft 1 (Url.Builder.toQuery [ Url.Builder.string "search" text ]))))
                                , Button.settings ctx.settings
                                ]
                                (T.allIn ctx.locale group.total name)
                            ]
                        ]

                    else
                        []
                   )
            )
        ]


row : Context -> (String -> String -> String) -> String -> Hit -> Html Msg
row ctx href text hit =
    ListItem.view
        ([ ListItem.icon (Ui.kindIcon hit.kind)
         , ListItem.href (href hit.kind hit.id)
         , ListItem.highlight text
         , ListItem.trailing [ Badge.view [ Badge.tone (Ui.statusTone hit.status), Badge.settings ctx.settings ] (Status.name ctx.locale hit.status) ]
         ]
            ++ (if hit.number == "" then
                    []

                else
                    [ ListItem.secondary hit.number ]
               )
        )
        hit.title
