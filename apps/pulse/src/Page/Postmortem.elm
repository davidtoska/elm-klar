module Page.Postmortem exposing (Model, Msg, init, isDirty, update, view)

{-| Screen 19: one postmortem. The document with its contents beside it, the numbers of the incident as tiles,
who has approved it, the discussion and the action items. The buttons follow the server's state machine: a
draft goes to review, a review is approved or sent back with a reason, and an approved one is published when
no comment is open.
-}

import Api
import Api.Postmortems as Postmortems exposing (Detail)
import Context exposing (Context, Out(..))
import Copy.Incidents as Incidents
import Copy.Postmortems as Copy
import Dict
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as D
import Klar
import Klar.Api as KlarApi
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Badge as Badge
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommentThread as Thread
import Klar.EmptyState as EmptyState
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Link as Link
import Klar.Locale exposing (Locale)
import Klar.Markdown as Markdown
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay exposing (Overlay)
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote exposing (Remote)
import Klar.RemoteView as RemoteView
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Page.PostmortemParts as Parts
import Page.Postmortems as List_
import Route
import Url


type Dialog
    = Reviewers
    | Reject


type alias Model =
    { id : Int
    , detail : Remote Detail
    , thread : Thread.State
    , items : Table.State Int
    , modal : Modal.State
    , dialog : Dialog
    , reviewers : MultiSelect.State Int
    , people : Remote (List (Select.Option Int))
    , reason : String
    , fieldError : Maybe String
    , busy : Maybe Action
    , commentError : Maybe String
    , keys : KlarApi.Keys
    }


type Action
    = Request
    | Approve
    | SendBack
    | Publish
    | Post (Thread.Submission Int)
    | Settle


type Msg
    = Got Int (Result Remote.Problem Detail)
    | Retry
    | ThreadMsg Thread.Msg
    | ItemsMsg Table.Msg
    | ModalMsg Modal.Msg
    | Open String Dialog
    | ReviewersMsg (MultiSelect.Msg Int)
    | GotPeople String (Result Remote.Problem (List (Select.Option Int)))
    | RetryPeople
    | Reason String
    | Do Action
    | Resolve Int Bool
    | Done Action (KlarApi.Reply Detail)
    | ScrollTo String
    | NoOp


init : Context -> Int -> ( Model, Cmd Msg, List Out )
init ctx id =
    ( { id = id
      , detail = Remote.Loading
      , thread = Thread.init "postmortem-comments"
      , items = Table.init "postmortem-items"
      , modal = Modal.init "postmortem-dialog"
      , dialog = Reviewers
      , reviewers = MultiSelect.init "postmortem-reviewers"
      , people = Remote.NotAsked
      , reason = ""
      , fieldError = Nothing
      , busy = Nothing
      , commentError = Nothing
      , keys = KlarApi.keys ctx.keySeed
      }
    , Postmortems.load (Settings.locale ctx.settings) id (Got id)
    , []
    )


{-| A comment that is written but not posted.
-}
isDirty : Model -> Bool
isDirty model =
    not (String.isEmpty (String.trim (Thread.draft model.thread)))


searchPeople : Context -> Model -> String -> Cmd Msg
searchPeople ctx model q =
    let
        author =
            Remote.toMaybe model.detail |> Maybe.map (.row >> .author >> .id) |> Maybe.withDefault 0

        option =
            D.map3 (\id name role -> ( Select.option id name, id /= author && role /= "viewer" ))
                (D.field "id" D.int)
                (D.field "name" D.string)
                (D.field "role" D.string)
    in
    Api.get (Settings.locale ctx.settings)
        ("/users?active=1&pageSize=20&sort=name&dir=asc&q=" ++ Url.percentEncode q)
        (D.field "items" (D.list option) |> D.map (List.filter Tuple.second >> List.map Tuple.first))
        (GotPeople q)


update : Context -> Msg -> Model -> ( Model, Cmd Msg, List Out )
update ctx msg model =
    let
        l =
            Settings.locale ctx.settings
    in
    case msg of
        Got id result ->
            if id /= model.id then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.detail result of
                    ( detail, ended ) ->
                        ( { model | detail = detail }, Cmd.none, onlyIf ended SessionEnded )

        Retry ->
            ( { model | detail = Remote.refresh model.detail }, Postmortems.load l model.id (Got model.id), [] )

        ThreadMsg inner ->
            let
                ( thread, cmd ) =
                    Thread.update inner model.thread
            in
            ( { model | thread = thread }, Cmd.map ThreadMsg cmd, [] )

        ItemsMsg inner ->
            let
                ( items, cmd ) =
                    Table.update inner model.items
            in
            ( { model | items = items }, Cmd.map ItemsMsg cmd, [] )

        ModalMsg inner ->
            let
                ( modal, cmd ) =
                    Modal.update inner model.modal
            in
            ( { model | modal = modal }, Cmd.map ModalMsg cmd, [] )

        Open opener dialog ->
            let
                ( modal, cmd ) =
                    Modal.open opener model.modal
            in
            ( { model | modal = modal, dialog = dialog, reason = "", fieldError = Nothing, reviewers = MultiSelect.clear model.reviewers, people = Remote.Loading }
            , Cmd.batch
                [ Cmd.map ModalMsg cmd
                , if dialog == Reviewers then
                    searchPeople ctx model ""

                  else
                    Cmd.none
                ]
            , []
            )

        ReviewersMsg inner ->
            let
                ( reviewers, cmd ) =
                    MultiSelect.update inner model.reviewers

                q =
                    MultiSelect.query reviewers
            in
            if q /= MultiSelect.query model.reviewers then
                ( { model | reviewers = reviewers, people = Remote.refresh model.people }, Cmd.batch [ Cmd.map ReviewersMsg cmd, searchPeople ctx model q ], [] )

            else
                ( { model | reviewers = reviewers, fieldError = Nothing }, Cmd.map ReviewersMsg cmd, [] )

        GotPeople q result ->
            if q /= MultiSelect.query model.reviewers then
                ( model, Cmd.none, [] )

            else
                case Api.settle model.people result of
                    ( people, ended ) ->
                        ( { model | people = people }, Cmd.none, onlyIf ended SessionEnded )

        RetryPeople ->
            ( { model | people = Remote.refresh model.people }, searchPeople ctx model (MultiSelect.query model.reviewers), [] )

        Reason text ->
            ( { model | reason = text, fieldError = Nothing }, Cmd.none, [] )

        Do action ->
            perform ctx action model

        Resolve id resolved ->
            if model.busy /= Nothing then
                ( model, Cmd.none, [] )

            else
                let
                    ( keys, cmd ) =
                        Postmortems.resolveComment l id resolved (Done Settle) model.keys
                in
                ( { model | busy = Just Settle, keys = keys }, cmd, [] )

        Done action reply ->
            KlarApi.settle reply model.keys |> (\( keys, result ) -> done l action result { model | keys = keys })

        ScrollTo id ->
            -- the shell's main column scrolls, not the page; the focus brings the heading into view in both
            ( model, Klar.focus id NoOp, [] )

        NoOp ->
            ( model, Cmd.none, [] )


done : Locale -> Action -> Result Remote.Problem Detail -> Model -> ( Model, Cmd Msg, List Out )
done l action result model =
    case result of
        Ok detail ->
            let
                ( modal, cmd ) =
                    if List.member action [ Request, SendBack ] then
                        Modal.close model.modal

                    else
                        ( model.modal, Cmd.none )

                thread =
                    case action of
                        Post submission ->
                            Thread.acknowledge submission model.thread

                        _ ->
                            model.thread
            in
            ( { model | detail = Remote.Loaded detail, busy = Nothing, modal = modal, thread = thread, commentError = Nothing }
            , Cmd.batch [ Cmd.map ModalMsg cmd, focusAfter action ]
            , doneText l action |> Maybe.map (\text -> [ Notify Theme.Success text ]) |> Maybe.withDefault []
            )

        Err failure ->
            let
                -- a 409 carries the document as it is now: show it, so the buttons fit the state
                detail =
                    Remote.extension "current" Postmortems.detailDecoder failure
                        |> Maybe.map Remote.Loaded
                        |> Maybe.withDefault model.detail

                kept =
                    { model | busy = Nothing, detail = detail }

                fieldText =
                    Dict.values (KlarApi.fields failure) |> List.head
            in
            if KlarApi.sessionEnded failure then
                ( kept, Cmd.none, [ SessionEnded ] )

            else
                case ( action, fieldText ) of
                    ( Post _, _ ) ->
                        ( { kept | commentError = Just (Api.explain l failure) }, Cmd.none, [] )

                    ( Request, Just text ) ->
                        ( { kept | fieldError = Just text }, Cmd.none, [] )

                    ( SendBack, Just text ) ->
                        ( { kept | fieldError = Just text }, Cmd.none, [] )

                    _ ->
                        ( kept, Cmd.none, [ Notify Theme.Danger (Api.explain l failure) ] )


perform : Context -> Action -> Model -> ( Model, Cmd Msg, List Out )
perform ctx action model =
    let
        l =
            Settings.locale ctx.settings

        send write =
            let
                ( keys, cmd ) =
                    write (Done action) model.keys
            in
            ( { model | busy = Just action, keys = keys, commentError = Nothing, fieldError = Nothing }, cmd, [] )

        onRow change =
            Remote.toMaybe model.detail |> Maybe.map (.row >> change) |> Maybe.withDefault ( model, Cmd.none, [] )
    in
    if model.busy /= Nothing then
        ( model, Cmd.none, [] )

    else
        case action of
            Request ->
                if List.isEmpty (MultiSelect.values model.reviewers) then
                    ( { model | fieldError = Just (Copy.noChoice l) }, Cmd.none, [] )

                else
                    onRow (\row -> send (Postmortems.requestReview l row (MultiSelect.values model.reviewers)))

            Approve ->
                onRow (\row -> send (Postmortems.review l row "approve" ""))

            SendBack ->
                if String.isEmpty (String.trim model.reason) then
                    ( { model | fieldError = Just (Copy.reasonNeeded l) }, Cmd.none, [] )

                else
                    onRow (\row -> send (Postmortems.review l row "reject" model.reason))

            Publish ->
                send (Postmortems.publish l model.id)

            Post submission ->
                send (Postmortems.comment l model.id (Thread.submissionParent submission) (Thread.submissionBody submission))

            Settle ->
                ( model, Cmd.none, [] )


{-| Where the focus goes when the control that was pressed is off or gone. Posting empties the field, and
that turns the button off: the next comment is written there.
-}
focusAfter : Action -> Cmd Msg
focusAfter action =
    case action of
        Post _ ->
            Klar.focus "postmortem-comments-draft" NoOp

        Approve ->
            Klar.focus "postmortem-approval" NoOp

        -- the buttons that opened these two dialogs go away with the status
        Request ->
            Klar.focus "postmortem-approval" NoOp

        SendBack ->
            Klar.focus "postmortem-approval" NoOp

        Publish ->
            Klar.focus "print-postmortem" NoOp

        -- Resolve stays as Reopen
        Settle ->
            Cmd.none


doneText : Locale -> Action -> Maybe String
doneText l action =
    case action of
        Request ->
            Just (Copy.sent l)

        Approve ->
            Just (Copy.approved l)

        SendBack ->
            Just (Copy.rejected l)

        Publish ->
            Just (Copy.published l)

        Post _ ->
            Just (Copy.commentPosted l)

        Settle ->
            Nothing


onlyIf : Bool -> a -> List a
onlyIf yes value =
    if yes then
        [ value ]

    else
        []


view : Context -> Model -> { header : Html Msg, body : Html Msg, overlays : List (Overlay Msg) }
view ctx model =
    let
        l =
            Settings.locale ctx.settings
    in
    { header =
        PageHeader.view
            (PageHeader.backLink { href = Route.href Route.Postmortems, label = Copy.back l }
                :: (case Remote.toMaybe model.detail of
                        Just d ->
                            [ PageHeader.title d.row.title
                            , PageHeader.badges
                                [ Badge.view [ Badge.tone (List_.statusTone d.row.status), Badge.dot, Badge.settings ctx.settings ] (Copy.statusName l d.row.status)
                                , Badge.view [ Badge.tone Theme.Neutral, Badge.outline, Badge.settings ctx.settings ] (Copy.causeColumn l ++ ": " ++ Copy.causeName l d.row.rootCause)
                                ]
                            , PageHeader.subtitle (Incidents.label d.row.number ++ ", " ++ d.row.service ++ ". " ++ Copy.authorColumn l ++ ": " ++ d.row.author.name)
                            , PageHeader.actions (actions ctx model d)
                            ]

                        Nothing ->
                            [ PageHeader.title (Copy.startTitle l) ]
                   )
            )
    , body =
        Layout.stack [ Layout.gap 4 ]
            (RemoteView.view [ RemoteView.id "postmortem", RemoteView.onRetry Retry, RemoteView.settings ctx.settings ]
                model.detail
                (sections ctx model)
            )
    , overlays = [ dialogView ctx model ]
    }


actions : Context -> Model -> Detail -> List (Html Msg)
actions ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    List.filterMap identity
        [ Just (Link.view [ Link.id "print-postmortem", Link.settings ctx.settings ] (Link.internal (Route.href (Route.PrintPostmortem model.id))) (Copy.print l))
        , Just (Link.view [ Link.settings ctx.settings ] (Link.internal (Route.href (Route.Incident d.row.number))) (Incidents.label d.row.number))
        , if d.row.status == "draft" && ctx.can "postmortem.edit" then
            Just (Button.view [ Button.id "edit-postmortem", Button.href (Link.internal (Route.href (Route.PostmortemEdit model.id))), Button.settings ctx.settings ] (Copy.edit l))

          else
            Nothing
        , if d.row.status == "draft" && ctx.can "postmortem.edit" then
            Just (Button.view [ Button.primary, Button.id "request-review", Button.onClick (Open "request-review" Reviewers), Button.settings ctx.settings ] (Copy.requestReview l))

          else
            Nothing
        , if d.row.status == "in_review" && ctx.can "postmortem.publish" then
            Just
                (Button.view
                    [ Button.primary
                    , Button.id "publish"
                    , Button.disabled (blocked l d /= Nothing)
                    , Button.loading (model.busy == Just Publish)
                    , Button.onClick (Do Publish)
                    , Button.settings ctx.settings
                    ]
                    (Copy.publish l)
                )

          else
            Nothing
        ]


{-| Why the document cannot be published yet.
-}
blocked : Locale -> Detail -> Maybe String
blocked l d =
    if d.openThreads > 0 then
        Just (Copy.openThreads l d.openThreads)

    else if List.any (\r -> r.decision /= "approved") d.reviews then
        Just (Copy.publishWaits l)

    else
        Nothing


sections : Context -> Model -> Detail -> List (Html Msg)
sections ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    [ Parts.tiles ctx d
    , Layout.grid [ Layout.gap 4, Layout.columns 3, Layout.minColumn 280 ]
        [ Layout.stack [ Layout.gap 4, Layout.columnSpan 2 ]
            [ Card.view [ Card.title (Copy.document l), Card.headingLevel 2, Card.id "postmortem-document" ]
                [ Markdown.view (Parts.markdown ctx) d.body ]
            , Card.view [ Card.title (Copy.items l), Card.headingLevel 2 ] [ itemsTable ctx model d ]
            , Card.view [ Card.title (Copy.comments l), Card.headingLevel 2 ] [ discussion ctx model d ]
            ]
        , Layout.stack [ Layout.gap 4 ]
            [ Card.view [ Card.title (Copy.review l), Card.headingLevel 2 ] (approval ctx model d)
            , Card.view [ Card.title (Copy.contents l), Card.headingLevel 2 ] [ contents ctx d ]
            ]
        ]
    ]


{-| The headings of the document as buttons that scroll to them (Klar.Markdown, "headings").
-}
contents : Context -> Detail -> Html Msg
contents ctx d =
    Html.nav [ Attr.attribute "aria-label" (Copy.contents (Settings.locale ctx.settings)) ]
        [ Layout.stack [ Layout.gap 1, Layout.alignStart ]
            (Markdown.headings (Parts.markdown ctx) (Markdown.parse d.body)
                |> List.map
                    (\heading ->
                        Button.view
                            [ Button.link, Button.small, Button.onClick (ScrollTo (Markdown.headingId heading)), Button.settings ctx.settings ]
                            (Markdown.headingText heading)
                    )
            )
        ]


approval : Context -> Model -> Detail -> List (Html Msg)
approval ctx model d =
    let
        l =
            Settings.locale ctx.settings

        named =
            List.any (\r -> r.user.id == ctx.user.id) d.reviews

        deciding =
            List.member model.busy [ Just Approve, Just SendBack ]

        decision r =
            let
                said =
                    { at = Just r.at
                    , comment =
                        if String.isEmpty r.comment then
                            Nothing

                        else
                            Just r.comment
                    }
            in
            case r.decision of
                "approved" ->
                    ApprovalFlow.approved said

                "rejected" ->
                    ApprovalFlow.returned said

                _ ->
                    ApprovalFlow.pending

        seat r =
            ApprovalFlow.approver r.user (decision r)
    in
    case d.reviews of
        [] ->
            [ Text.muted (Copy.noReview l) ]

        first :: rest ->
            List.filterMap identity
                [ Just
                    (ApprovalFlow.view (.name >> Avatar.entry)
                        ([ ApprovalFlow.id "postmortem-approval"
                         , ApprovalFlow.headingLevel 3
                         , ApprovalFlow.ariaLabel (Copy.review l)
                         , ApprovalFlow.settings ctx.settings
                         ]
                            ++ (if d.canReview && named then
                                    [ ApprovalFlow.viewer (Just { id = ctx.user.id, name = ctx.user.name })
                                    , ApprovalFlow.onApprove (Do Approve)
                                    , ApprovalFlow.onReturn (Open "postmortem-approval" Reject)
                                    , ApprovalFlow.deciding deciding
                                    ]

                                else
                                    []
                               )
                        )
                        (ApprovalFlow.flow [ ApprovalFlow.step (Copy.reviewStep l) ApprovalFlow.all (seat first) (List.map seat rest) ])
                    )
                , if d.canReview && not named then
                    -- a lead or administrator nobody named: the flow offers its buttons to its own approvers only
                    Just
                        (Layout.row [ Layout.gap 2, Layout.wrap ]
                            [ Button.view [ Button.id "review-approve", Button.loading (model.busy == Just Approve), Button.onClick (Do Approve), Button.settings ctx.settings ] (Copy.pick l "Approve" "Godkjenn")
                            , Button.view [ Button.id "review-reject", Button.onClick (Open "review-reject" Reject), Button.settings ctx.settings ] (Copy.reject l)
                            ]
                        )

                  else
                    Nothing
                , if d.row.status == "in_review" then
                    Maybe.map (\why -> Html.div [ Attr.id "publish-blocked" ] [ Text.muted why ]) (blocked l d)

                  else
                    Nothing
                ]


discussion : Context -> Model -> Detail -> Html Msg
discussion ctx model d =
    let
        l =
            Settings.locale ctx.settings

        comment c =
            Thread.comment { id = c.id, author = c.author.name, body = c.body, at = c.at }
                |> Thread.resolved c.resolved
                |> (case c.parent of
                        Just parent ->
                            Thread.replyTo parent

                        Nothing ->
                            identity
                   )
    in
    Thread.view ThreadMsg
        ([ Thread.sending (model.busy /= Nothing)
         , Thread.errorMaybe model.commentError
         , Thread.maxLength 4000
         , Thread.settings ctx.settings
         ]
            ++ (if ctx.can "incident.note" && d.row.status /= "published" then
                    [ Thread.onSubmit (Post >> Do), Thread.onResolve Resolve ]

                else
                    []
               )
        )
        { label = Copy.comments l, ids = Ids.int, comments = Remote.Loaded (List.map comment d.comments) }
        model.thread


itemsTable : Context -> Model -> Detail -> Html Msg
itemsTable ctx model d =
    let
        l =
            Settings.locale ctx.settings
    in
    if List.isEmpty d.items then
        EmptyState.view [ EmptyState.title (Copy.noItems l), EmptyState.settings ctx.settings ]

    else
        Table.view ItemsMsg
            [ Table.columns (Parts.itemColumns ctx)
            , Table.remote (Remote.Loaded d.items)
            , Table.rowId Ids.int .id
            , Table.rowLabel .title
            , Table.ariaLabel (Copy.items l)
            , Table.unpaged
            , Table.settings ctx.settings
            ]
            model.items


dialogView : Context -> Model -> Overlay Msg
dialogView ctx model =
    let
        l =
            Settings.locale ctx.settings

        ( title, field, action ) =
            case model.dialog of
                Reviewers ->
                    ( Copy.requestReview l
                    , MultiSelect.view ReviewersMsg
                        [ MultiSelect.label (Copy.reviewers l)
                        , MultiSelect.hint (Copy.reviewersHint l)
                        , MultiSelect.remote model.people
                        , MultiSelect.serverSearch
                        , MultiSelect.onRetry RetryPeople
                        , MultiSelect.errorMaybe model.fieldError
                        , MultiSelect.settings ctx.settings
                        ]
                        model.reviewers
                    , Request
                    )

                Reject ->
                    ( Copy.reject l
                    , TextArea.view
                        [ TextArea.id "reject-reason"
                        , TextArea.label (Copy.rejectReason l)
                        , TextArea.hint (Copy.rejectHint l)
                        , TextArea.value model.reason
                        , TextArea.onInput Reason
                        , TextArea.maxLength 4000
                        , TextArea.errorMaybe model.fieldError
                        , TextArea.settings ctx.settings
                        ]
                    , SendBack
                    )
    in
    Modal.view ModalMsg
        [ Modal.busy (model.busy == Just action)
        , Modal.footer
            [ Button.view [ Button.primary, Button.id "postmortem-send", Button.loading (model.busy == Just action), Button.onClick (Do action), Button.settings ctx.settings ] (Copy.send l) ]
        , Modal.settings ctx.settings
        ]
        model.modal
        title
        [ field ]
