module Page.Logs.Detail exposing (Ask(..), Model, Msg, forTail, init, open, refilter, selected, showContext, update, view)

{-| The pane beside the log lines (screen 7). `Values` counts the commonest values of the lines in the list (slice
X6); the other tabs are about the line that is open: the event, its neighbours on the host, the lines of the same
trace over all services, and its fields. A value pressed here is an `Ask` to the page, which owns the filter.
-}

import Api
import Api.Logs as Logs exposing (Line)
import Context exposing (Context)
import Copy.LogDetail as Copy
import Copy.Logs as LogCopy
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar
import Klar.Button as Button
import Klar.DescriptionList as DescriptionList
import Klar.Format as Format
import Klar.Icon as Icon
import Klar.JsonViewer as JsonViewer
import Klar.Layout as Layout
import Klar.ListItem as ListItem
import Klar.Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Rule as Rule exposing (Rule)
import Klar.Settings as Settings
import Klar.Tabs as Tabs
import Klar.Text as Text
import Klar.Theme as Theme
import Page.Logs.Filter as Filter
import Set
import Time
import Ui


type Tab
    = Values
    | Event
    | Around
    | Trace
    | Fields


type alias Model =
    { tabs : Tabs.State Tab
    , line : Maybe Line
    , event : Remote D.Value
    , viewer : JsonViewer.State
    , context : Remote Logs.Context
    , contextFor : Maybe Int
    , trace : Remote (List Line)
    , traceFor : Maybe Int
    , facets : Remote (List Logs.Facet)
    , facetsFor : String
    , filter : String
    , counts : Bool
    }


type Msg
    = TabsMsg (Tabs.Msg Tab)
    | ViewerMsg JsonViewer.Msg
    | GotEvent Int (Result Remote.Problem D.Value)
    | GotContext Int (Result Remote.Problem Logs.Context)
    | GotTrace Int (Result Remote.Problem (List Line))
    | GotFacets String (Result Remote.Problem (List Logs.Facet))
    | Retry
    | Chose String String Bool
    | OpenLine Line
    | Focused


{-| What the page does with the answer of `update`: a new filter, or the end of the session.
-}
type Ask
    = Filter (Rule -> Rule)
    | Ended


init : Model
init =
    { tabs = Tabs.init "log-tabs" Values
    , line = Nothing
    , event = Remote.Loading
    , viewer = JsonViewer.init "log-json" |> JsonViewer.expandAll
    , context = Remote.Loading
    , contextFor = Nothing
    , trace = Remote.Loading
    , traceFor = Nothing
    , facets = Remote.Loading
    , facetsFor = ""
    , filter = ""
    , counts = True
    }


{-| The pane beside the live tail: the same without Values, since a stream has no range to count in.
-}
forTail : Model
forTail =
    { init | tabs = Tabs.init "log-tabs" Event, counts = False }


selected : Model -> Maybe Line
selected model =
    model.line


{-| The filter of the list is another one now; the string is the path that counts its values. It is read when the tab
is on screen.
-}
refilter : Context -> String -> Model -> ( Model, Cmd Msg )
refilter ctx path model =
    load ctx { model | filter = path }


open : Context -> Line -> Model -> ( Model, Cmd Msg )
open ctx line model =
    let
        tabs =
            if Tabs.active model.tabs == Values then
                Tabs.setActive Event model.tabs

            else
                model.tabs
    in
    choose ctx line { model | tabs = tabs }


showContext : Context -> Line -> Model -> ( Model, Cmd Msg )
showContext ctx line model =
    choose ctx line { model | tabs = Tabs.setActive Around model.tabs }


choose : Context -> Line -> Model -> ( Model, Cmd Msg )
choose ctx line model =
    let
        ( next, cmd ) =
            load ctx { model | line = Just line, event = Remote.Loading }
    in
    ( next
    , Cmd.batch [ cmd, Api.get (Settings.locale ctx.settings) ("/logs/" ++ String.fromInt line.id) D.value (GotEvent line.id) ]
    )


{-| Reads what the tab on screen needs and does not have yet.
-}
load : Context -> Model -> ( Model, Cmd Msg )
load ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    case ( Tabs.active model.tabs, model.line ) of
        ( Values, _ ) ->
            if model.filter == "" || model.filter == model.facetsFor then
                ( model, Cmd.none )

            else
                ( { model | facetsFor = model.filter, facets = Remote.refresh model.facets }
                , Api.get l model.filter Logs.facetsDecoder (GotFacets model.filter)
                )

        ( Around, Just line ) ->
            if model.contextFor == Just line.id then
                ( model, Cmd.none )

            else
                ( { model | contextFor = Just line.id, context = Remote.Loading }
                , Api.get l (Logs.contextPath line.id) Logs.contextDecoder (GotContext line.id)
                )

        ( Trace, Just line ) ->
            case line.trace of
                Just id ->
                    if model.traceFor == Just id then
                        ( model, Cmd.none )

                    else
                        ( { model | traceFor = Just id, trace = Remote.Loading }
                        , Api.get l ("/traces/" ++ String.fromInt id) (D.field "items" (D.list Logs.lineDecoder)) (GotTrace id)
                        )

                Nothing ->
                    ( model, Cmd.none )

        _ ->
            ( model, Cmd.none )


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Ask )
update ctx msg model =
    let
        quiet ( m, c ) =
            ( m, c, [] )

        settled put before result =
            case Api.settle before result of
                ( next, ended ) ->
                    ( put next
                    , Cmd.none
                    , if ended then
                        [ Ended ]

                      else
                        []
                    )

        only yes answer =
            if yes then
                answer

            else
                ( model, Cmd.none, [] )
    in
    case msg of
        TabsMsg inner ->
            let
                ( tabs, cmd ) =
                    Tabs.update inner model.tabs

                ( next, more ) =
                    load ctx { model | tabs = tabs }
            in
            ( next, Cmd.batch [ Cmd.map TabsMsg cmd, more ], [] )

        ViewerMsg inner ->
            JsonViewer.update inner model.viewer |> Tuple.mapBoth (\v -> { model | viewer = v }) (Cmd.map ViewerMsg) |> quiet

        GotEvent id result ->
            only (Maybe.map .id model.line == Just id) (settled (\r -> { model | event = r }) model.event result)

        GotContext id result ->
            only (model.contextFor == Just id) (settled (\r -> { model | context = r }) model.context result)

        GotTrace id result ->
            only (model.traceFor == Just id) (settled (\r -> { model | trace = r }) model.trace result)

        GotFacets path result ->
            only (model.facetsFor == path)
                (case result of
                    Err failure ->
                        if Remote.kind failure == Remote.validation then
                            -- the list says what is wrong with the search
                            ( { model | facets = Remote.Loaded [] }, Cmd.none, [] )

                        else
                            settled (\r -> { model | facets = r }) model.facets result

                    Ok _ ->
                        settled (\r -> { model | facets = r }) model.facets result
                )

        Retry ->
            let
                again =
                    { model | contextFor = Nothing, traceFor = Nothing, facetsFor = "" }
            in
            case ( Tabs.active model.tabs, model.line ) of
                ( Values, _ ) ->
                    load ctx again |> quiet

                ( _, Just line ) ->
                    choose ctx line again |> quiet

                _ ->
                    ( model, Cmd.none, [] )

        Chose field value leaveOut ->
            ( model
            , if leaveOut && Tabs.active model.tabs == Values then
                -- the value leaves the list with its button
                Klar.focus "log-facets" Focused

              else
                Cmd.none
            , [ Filter
                    (if leaveOut then
                        Filter.exclude field value

                     else
                        Filter.toggle field value
                    )
              ]
            )

        OpenLine line ->
            choose ctx line model |> quiet

        Focused ->
            ( model, Cmd.none, [] )


{-| What was drawn before the answer that is not used.
-}
keep : Remote a -> Remote a
keep before =
    Remote.toMaybe before |> Maybe.map Remote.Loaded |> Maybe.withDefault before



-- VIEW


view : Context -> Rule -> Model -> Html Msg
view ctx rule model =
    let
        l =
            Settings.locale ctx.settings

        tab key text body =
            Tabs.tab key text |> Tabs.withPanel (\_ -> body ())

        ofLine draw () =
            Maybe.map draw model.line |> Maybe.withDefault (Text.muted (Copy.pickLine l))
    in
    Tabs.view TabsMsg
        [ Tabs.ariaLabel (LogCopy.detailAria l)
        , Tabs.small
        , Tabs.settings ctx.settings
        , Tabs.tabs
            ((if model.counts then
                [ tab Values (Copy.valuesTab l) (\_ -> facetsView ctx rule model) ]

              else
                []
             )
                ++ [ tab Event (LogCopy.eventTab l) (ofLine (\_ -> eventView ctx model))
                   , tab Around (LogCopy.contextTab l) (ofLine (\_ -> contextView ctx model))
                   , tab Trace (Copy.traceTab l) (ofLine (traceView ctx model))
                   , tab Fields (Copy.fieldsTab l) (ofLine (\_ -> fieldsView ctx rule model))
                   ]
            )
        ]
        model.tabs


remote : Context -> String -> Remote a -> (a -> List (Html Msg)) -> Html Msg
remote ctx id data draw =
    Layout.stack [ Layout.gap 3 ]
        (RemoteView.view [ RemoteView.id id, RemoteView.onRetry Retry, RemoteView.settings ctx.settings ] data draw)


facetsView : Context -> Rule -> Model -> Html Msg
facetsView ctx rule model =
    let
        l =
            Settings.locale ctx.settings

        one facet =
            Layout.stack [ Layout.gap 1, Layout.id ("facet-" ++ facet.field) ]
                (Text.strong (Copy.facetName l facet.field)
                    :: (if List.isEmpty facet.values then
                            [ Text.muted (Copy.noValues l) ]

                        else
                            [ ListItem.list [ ListItem.ariaLabel (Copy.facetName l facet.field), ListItem.undivided, ListItem.density Theme.Compact ]
                                (List.map (value facet.field) facet.values)
                            , if facet.more > 0 then
                                Text.caption (Copy.moreValues l facet.more)

                              else
                                Html.text ""
                            , if facet.capped then
                                Text.caption (Copy.facetCapped l)

                              else
                                Html.text ""
                            ]
                       )
                )

        value field v =
            ListItem.view
                [ ListItem.onClick (Chose field v.value False)
                , ListItem.meta (Format.int l v.count)
                , ListItem.selected (Filter.has field v.value rule)
                , ListItem.trailing [ excludeButton l field v.value ]
                ]
                v.label
    in
    remote ctx
        "log-facets"
        model.facets
        (\facets -> Text.muted (Copy.valuesLead l) :: List.map one facets)


excludeButton : Locale -> String -> String -> Html Msg
excludeButton l field value =
    Button.iconOnly [ Button.ghost, Button.small, Button.onClick (Chose field value True) ] Icon.minus (Copy.exclude l (String.toLower (Copy.fieldName l field)) value)


eventView : Context -> Model -> Html Msg
eventView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    remote ctx
        "log-detail"
        model.event
        (\value -> [ JsonViewer.view ViewerMsg [ JsonViewer.rootLabel "event", JsonViewer.ariaLabel (LogCopy.eventTab l), JsonViewer.maxHeight 420, JsonViewer.settings ctx.settings ] model.viewer value ])


contextView : Context -> Model -> Html Msg
contextView ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    remote ctx
        "log-context"
        model.context
        (\found ->
            if List.length found.lines <= 1 then
                [ Text.muted (LogCopy.contextEmpty l) ]

            else
                [ Html.ol [ Attr.attribute "aria-label" (LogCopy.contextTab l), Attr.attribute "data-count" (String.fromInt (List.length found.lines)) ]
                    (List.map (contextLine ctx found.anchor) found.lines)
                ]
        )


contextLine : Context -> Int -> Line -> Html Msg
contextLine ctx anchor line =
    let
        words =
            Ui.clock ctx.settings (Time.millisToPosix line.ts) ++ "  " ++ line.level ++ "  " ++ line.message
    in
    if line.id == anchor then
        Html.li [ Attr.attribute "aria-current" "true" ] [ Text.strong words ]

    else
        Html.li [] [ Text.mono words ]


{-| The lines of the trace over all services, the time counted from the first. The first error is marked: what broke
first is what one looks for.
-}
traceView : Context -> Model -> Line -> Html Msg
traceView ctx model line =
    let
        l =
            Settings.locale ctx.settings

        isError each =
            each.level == "error" || each.level == "fatal"

        row start firstBad each =
            ListItem.view
                ([ ListItem.onClick (OpenLine each)
                 , ListItem.selected (each.id == line.id)
                 , ListItem.secondary (each.serviceName ++ " · " ++ each.level)
                 , ListItem.meta
                    ((if Just each.id == firstBad then
                        Copy.firstError l ++ " · "

                      else
                        ""
                     )
                        ++ Copy.deltaText l (each.ts - start)
                    )
                 ]
                    ++ (if isError each then
                            [ ListItem.accent Theme.Danger ]

                        else
                            []
                       )
                )
                each.message
    in
    if line.trace == Nothing then
        Text.muted (Copy.noTrace l)

    else
        remote ctx
            "log-trace"
            model.trace
            (\lines ->
                case lines of
                    [] ->
                        [ Text.muted (Copy.traceEmpty l) ]

                    first :: _ ->
                        [ Text.muted (Copy.traceCount l (List.length lines) (Set.size (Set.fromList (List.map .serviceKey lines))))
                        , ListItem.list [ ListItem.ariaLabel (Copy.traceTab l), ListItem.bordered ]
                            (List.map (row first.ts (List.filter isError lines |> List.head |> Maybe.map .id)) lines)
                        ]
            )


{-| Every field of the line. One the filter knows has a plus (only this) and a minus (leave it out).
-}
fieldsView : Context -> Rule -> Model -> Html Msg
fieldsView ctx rule model =
    let
        l =
            Settings.locale ctx.settings

        item ( field, value ) =
            DescriptionList.html (Copy.fieldName l field)
                (if List.member field [ "service", "level", "host", "status", "trace" ] then
                    Layout.row [ Layout.gap 1 ]
                        [ Text.text value
                        , Layout.spacer
                        , Button.iconOnly
                            [ Button.ghost
                            , Button.small
                            , Button.id ("only-" ++ field)

                            -- off without losing the focus of the person who just pressed it
                            , Button.ariaDisabled (Filter.has field value rule)
                            , Button.onClick (Chose field value False)
                            ]
                            Icon.plus
                            (Copy.only l (String.toLower (Copy.fieldName l field)) value)
                        , excludeButton l field value
                        ]

                 else
                    Text.text value
                )
    in
    remote ctx
        "log-fields"
        model.event
        (\value -> [ DescriptionList.view [ DescriptionList.settings ctx.settings ] (List.map item (Logs.fieldsOf (Time.millisToPosix >> Ui.clock ctx.settings) value)) ])
