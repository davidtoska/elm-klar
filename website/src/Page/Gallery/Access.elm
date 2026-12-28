module Page.Gallery.Access exposing (Model, Msg, init, subscriptions, update, view)

{-| Gallery page: roles and approvals. A permission matrix whose roles inherit from
each other, with Save and Discard around it, and an approval flow in which the viewer
approves or rejects and the displayed state follows at once.

The matrix keeps its values here, in `Decisions`: only what was said directly about a
role. A role without a decision inherits from its parent, and the matrix is told both
(`PermissionMatrix.cell`). A change says what a role should have of its own, or nothing,
which removes the decision so that the cell inherits again.

-}

import Dict exposing (Dict)
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.ApprovalFlow as ApprovalFlow
import Klar.Avatar as Avatar
import Klar.Button as Button
import Klar.Layout as Layout
import Klar.Locale exposing (Locale)
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextArea as TextArea
import Klar.Theme as Theme
import Process
import Set exposing (Set)
import Showcase.Config as Config
import Showcase.Doc as Doc
import Showcase.Options as Options
import Showcase.Sample as Sample
import Task
import Time



-- ROLES AND PERMISSIONS


type Role
    = Picker
    | Dispatcher
    | Supervisor
    | Administrator


type Permission
    = ViewOrders
    | EditOrders
    | CancelOrders
    | ViewStock
    | AdjustStock
    | ExportReports
    | ManageUsers


roleKey : Role -> String
roleKey role =
    case role of
        Picker ->
            "picker"

        Dispatcher ->
            "dispatcher"

        Supervisor ->
            "supervisor"

        Administrator ->
            "administrator"


roleName : Role -> String
roleName role =
    case role of
        Picker ->
            "Picker"

        Dispatcher ->
            "Dispatcher"

        Supervisor ->
            "Supervisor"

        Administrator ->
            "Administrator"


permissionKey : Permission -> String
permissionKey permission =
    case permission of
        ViewOrders ->
            "view-orders"

        EditOrders ->
            "edit-orders"

        CancelOrders ->
            "cancel-orders"

        ViewStock ->
            "view-stock"

        AdjustStock ->
            "adjust-stock"

        ExportReports ->
            "export-reports"

        ManageUsers ->
            "manage-users"


{-| The role whose permissions a role has unless it says otherwise.
-}
parent : Role -> Maybe Role
parent role =
    case role of
        Dispatcher ->
            Just Picker

        Supervisor ->
            Just Dispatcher

        _ ->
            Nothing


{-| What was said directly about a role and a permission. Everything else is inherited.
-}
type alias Decisions =
    Dict ( String, String ) Bool


{-| What a role may do: what was said for it, or else what its parent may.
-}
effective : Decisions -> Role -> Permission -> Bool
effective decisions role permission =
    if role == Administrator then
        True

    else
        case Dict.get ( roleKey role, permissionKey permission ) decisions of
            Just own ->
                own

            Nothing ->
                case parent role of
                    Just above ->
                        effective decisions above permission

                    Nothing ->
                        False


{-| Both what was said for the role and what it would inherit: the matrix decides what to
show, how to toggle and when a cell can go back to inheriting.
-}
cellOf : Decisions -> Role -> Permission -> PermissionMatrix.Cell
cellOf decisions role permission =
    if role == Administrator then
        PermissionMatrix.direct PermissionMatrix.granted

    else
        PermissionMatrix.cell
            { own = Dict.get ( roleKey role, permissionKey permission ) decisions |> Maybe.map PermissionMatrix.fromBool
            , inherited =
                parent role
                    |> Maybe.map
                        (\above ->
                            { access = PermissionMatrix.fromBool (effective decisions above permission)
                            , from = Just (roleName above)
                            }
                        )
            }


{-| A change is what a role should have of its own: an access to store, or nothing, which
removes the decision and lets the cell inherit again. No inheritance logic is needed here.
-}
applyChange : PermissionMatrix.Change Role Permission -> Decisions -> Decisions
applyChange change decisions =
    let
        key =
            ( roleKey (PermissionMatrix.changedRole change), permissionKey (PermissionMatrix.changedPermission change) )
    in
    case PermissionMatrix.newAccess change of
        Just access ->
            Dict.insert key (PermissionMatrix.isGranted access) decisions

        Nothing ->
            Dict.remove key decisions


initialDecisions : Decisions
initialDecisions =
    [ ( Picker, ViewOrders, True )
    , ( Picker, ViewStock, True )
    , ( Dispatcher, EditOrders, True )
    , ( Dispatcher, CancelOrders, True )
    , ( Supervisor, AdjustStock, True )
    , ( Supervisor, ExportReports, True )
    , ( Supervisor, CancelOrders, False )
    ]
        |> List.map (\( role, permission, own ) -> ( ( roleKey role, permissionKey permission ), own ))
        |> Dict.fromList


theMatrix : Decisions -> PermissionMatrix.Matrix Role Permission
theMatrix decisions =
    matrixOf (cellOf decisions)


{-| The editable demo: its cells, with the reason a refused save gave for each cell it named.
-}
refusedMatrix : Dict ( String, String ) String -> Decisions -> PermissionMatrix.Matrix Role Permission
refusedMatrix refusals decisions =
    matrixOf
        (\role permission ->
            case Dict.get ( roleKey role, permissionKey permission ) refusals of
                Just reason ->
                    cellOf decisions role permission |> PermissionMatrix.refused reason

                Nothing ->
                    cellOf decisions role permission
        )


{-| The demo's pretend server refuses a save that changes Manage users: it names those cells.
-}
refusedBySave : List (PermissionMatrix.Change Role Permission) -> Dict ( String, String ) String
refusedBySave changes =
    changes
        |> List.filter (\c -> PermissionMatrix.changedPermission c == ManageUsers)
        |> List.map (\c -> ( ( roleKey (PermissionMatrix.changedRole c), permissionKey ManageUsers ), "Only an administrator can change who manages users" ))
        |> Dict.fromList


matrixOf : (Role -> Permission -> PermissionMatrix.Cell) -> PermissionMatrix.Matrix Role Permission
matrixOf cellAt =
    PermissionMatrix.matrix
        { roles =
            [ PermissionMatrix.role Picker "Picker"
            , PermissionMatrix.role Dispatcher "Dispatcher"
            , PermissionMatrix.role Supervisor "Supervisor"
            , PermissionMatrix.role Administrator "Administrator"
                |> PermissionMatrix.locked "Administrator always has every permission"
            ]
        , roleKey = roleKey
        , permissions =
            [ PermissionMatrix.permission ViewOrders "View orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission EditOrders "Edit orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission CancelOrders "Cancel orders" |> PermissionMatrix.inGroup "Orders"
            , PermissionMatrix.permission ViewStock "View stock" |> PermissionMatrix.inGroup "Stock"
            , PermissionMatrix.permission AdjustStock "Adjust stock" |> PermissionMatrix.inGroup "Stock"
            , PermissionMatrix.permission ExportReports "Export reports" |> PermissionMatrix.inGroup "Reports"
            , PermissionMatrix.permission ManageUsers "Manage users"
            ]
        , permissionKey = permissionKey
        , cell = cellAt
        }


{-| 200 permissions in 12 groups and 25 roles, to see that it stays quick.
-}
bigMatrix : Set ( Int, Int ) -> PermissionMatrix.Matrix Int Int
bigMatrix given =
    PermissionMatrix.matrix
        { roles =
            List.range 1 25
                |> List.map (\i -> PermissionMatrix.role i ("Role " ++ String.fromInt i))
        , roleKey = String.fromInt
        , permissions =
            List.range 1 200
                |> List.map
                    (\i ->
                        PermissionMatrix.permission i ("Permission " ++ String.fromInt i)
                            |> PermissionMatrix.inGroup ("Module " ++ String.fromInt (1 + (i - 1) // 17))
                    )
        , permissionKey = String.fromInt
        , cell =
            \r p -> PermissionMatrix.direct (PermissionMatrix.fromBool (Set.member ( r, p ) given))
        }


initialBig : Set ( Int, Int )
initialBig =
    List.range 1 25
        |> List.concatMap (\r -> List.range 1 200 |> List.filter (\p -> modBy 5 (r * 3 + p) == 0) |> List.map (\p -> ( r, p )))
        |> Set.fromList



-- APPROVERS


type User
    = Ada
    | Grace
    | Alan
    | Edsger
    | Barbara


userKey : User -> String
userKey user =
    case user of
        Ada ->
            "ada"

        Grace ->
            "grace"

        Alan ->
            "alan"

        Edsger ->
            "edsger"

        Barbara ->
            "barbara"


userName : User -> String
userName user =
    case user of
        Ada ->
            "Ada Lovelace"

        Grace ->
            "Grace Hopper"

        Alan ->
            "Alan Turing"

        Edsger ->
            "Edsger Dijkstra"

        Barbara ->
            "Barbara Liskov"


personOf : User -> Avatar.Entry
personOf user =
    Avatar.entry (userName user)


type Verdict
    = Yes
    | No
    | Back


type alias Verdicted =
    { verdict : Verdict
    , at : Time.Posix
    , comment : Maybe String
    }


daysBefore : Int -> Time.Posix -> Time.Posix
daysBefore days time =
    Time.millisToPosix (Time.posixToMillis time - days * 86400000)


daysAfter : Int -> Time.Posix -> Time.Posix
daysAfter days time =
    daysBefore (negate days) time


initialDecisionsOfUsers : Dict String Verdicted
initialDecisionsOfUsers =
    Dict.fromList
        [ ( userKey Ada, { verdict = Yes, at = daysBefore 2 Sample.now, comment = Just "Matches the return." } ) ]


decisionOf : Dict String Verdicted -> User -> ApprovalFlow.Decision
decisionOf decisions user =
    case Dict.get (userKey user) decisions of
        Nothing ->
            ApprovalFlow.pending

        Just decided ->
            case decided.verdict of
                Yes ->
                    ApprovalFlow.approved { at = Just decided.at, comment = decided.comment }

                No ->
                    ApprovalFlow.rejected { at = Just decided.at, comment = decided.comment }

                Back ->
                    ApprovalFlow.returned { at = Just decided.at, comment = decided.comment }


who : Dict String Verdicted -> User -> ApprovalFlow.Approver User
who decisions user =
    ApprovalFlow.approver user (decisionOf decisions user)


{-| The credit note: the team lead, then finance (either of two), then the director.
-}
creditNote : Dict String Verdicted -> ApprovalFlow.Flow User
creditNote decisions =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead" ApprovalFlow.all (who decisions Ada) []
        , ApprovalFlow.step "Finance"
            ApprovalFlow.any
            (who decisions Grace)
            [ who decisions Alan ]
            |> ApprovalFlow.withDue (daysAfter 2 Sample.now)
        , ApprovalFlow.step "Director" ApprovalFlow.all (who decisions Edsger) []
        ]


{-| A purchase request, to show the other statuses: finance is late.
-}
lateRequest : ApprovalFlow.Flow User
lateRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead"
            ApprovalFlow.all
            (ApprovalFlow.approver Ada (ApprovalFlow.approved { at = Just (daysBefore 6 Sample.now), comment = Nothing }))
            []
        , ApprovalFlow.step "Finance"
            ApprovalFlow.all
            (ApprovalFlow.approver Grace (ApprovalFlow.approved { at = Just (daysBefore 5 Sample.now), comment = Nothing }))
            [ ApprovalFlow.approver Alan ApprovalFlow.pending ]
            |> ApprovalFlow.withDue (daysBefore 1 Sample.now)
        , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver Edsger ApprovalFlow.pending) []
        ]


rejectedRequest : ApprovalFlow.Flow User
rejectedRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead"
            ApprovalFlow.all
            (ApprovalFlow.approver Ada (ApprovalFlow.approved { at = Just (daysBefore 4 Sample.now), comment = Nothing }))
            []
        , ApprovalFlow.step "Finance"
            ApprovalFlow.all
            (ApprovalFlow.approver Grace (ApprovalFlow.rejected { at = Just (daysBefore 3 Sample.now), comment = Just "The amount does not match the invoice." }))
            [ ApprovalFlow.approver Alan ApprovalFlow.pending ]
        , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver Edsger ApprovalFlow.pending) []
        ]


{-| Returned for changes at the finance step, by Barbara on behalf of Grace: the flow
waits for its author, and the director waits too.
-}
returnedRequest : ApprovalFlow.Flow User
returnedRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead"
            ApprovalFlow.all
            (ApprovalFlow.approver Ada (ApprovalFlow.approved { at = Just (daysBefore 4 Sample.now), comment = Nothing }))
            []
        , ApprovalFlow.step "Finance"
            ApprovalFlow.any
            (ApprovalFlow.approver Grace (ApprovalFlow.returned { at = Just (daysBefore 2 Sample.now), comment = Just "Attach the receipt for the hotel." })
                |> ApprovalFlow.decidedBy Barbara
            )
            [ ApprovalFlow.approver Alan ApprovalFlow.pending ]
        , ApprovalFlow.step "Director" ApprovalFlow.all (ApprovalFlow.approver Edsger ApprovalFlow.pending) []
        ]


{-| The team lead step settled by someone with the authority (an HR override).
-}
overriddenRequest : ApprovalFlow.Flow User
overriddenRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead" ApprovalFlow.all (ApprovalFlow.approver Ada ApprovalFlow.pending) []
            |> ApprovalFlow.overriddenBy Barbara (ApprovalFlow.rejected { at = Just (daysBefore 1 Sample.now), comment = Just "Outside the travel policy." })
        , ApprovalFlow.step "Finance" ApprovalFlow.all (ApprovalFlow.approver Grace ApprovalFlow.pending) []
        ]


{-| Two of three must approve: one approved and one rejected, so the third decides.
-}
boardRequest : ApprovalFlow.Flow User
boardRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Board"
            (ApprovalFlow.atLeast 2)
            (ApprovalFlow.approver Ada (ApprovalFlow.approved { at = Just (daysBefore 2 Sample.now), comment = Nothing }))
            [ ApprovalFlow.approver Grace (ApprovalFlow.rejected { at = Just (daysBefore 1 Sample.now), comment = Just "Not this quarter." })
            , ApprovalFlow.approver Alan ApprovalFlow.pending
            ]
        ]


approvedRequest : ApprovalFlow.Flow User
approvedRequest =
    ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead"
            ApprovalFlow.all
            (ApprovalFlow.approver Ada (ApprovalFlow.approved { at = Just (daysBefore 4 Sample.now), comment = Nothing }))
            []
        , ApprovalFlow.step "Finance"
            ApprovalFlow.any
            (ApprovalFlow.approver Grace ApprovalFlow.pending)
            [ ApprovalFlow.approver Alan (ApprovalFlow.approved { at = Just (daysBefore 3 Sample.now), comment = Just "Within budget." }) ]
        ]



-- MODEL


type alias Model =
    { matrix : PermissionMatrix.State
    , decisions : Decisions
    , saved : Decisions

    -- the cells the last refused save named, with its reason
    , refusals : Dict ( String, String ) String
    , outcome : Maybe String
    , readOnly : PermissionMatrix.State
    , loading : PermissionMatrix.State
    , failing : PermissionMatrix.State
    , refreshing : PermissionMatrix.State
    , stale : PermissionMatrix.State
    , emptied : PermissionMatrix.State
    , retries : Int
    , big : PermissionMatrix.State
    , bigVirtual : PermissionMatrix.State
    , bigGrants : Set ( Int, Int )
    , viewer : Maybe User
    , users : Dict String Verdicted
    , rejecting : Bool
    , reason : String

    -- a decision is on its way (the demo waits a moment, as a server would)
    , deciding : Bool
    }


type Msg
    = MatrixMsg PermissionMatrix.Msg
    | CellsChanged (List (PermissionMatrix.Change Role Permission))
    | Save
    | Discard
    | ReadOnlyMsg PermissionMatrix.Msg
    | LoadingMsg PermissionMatrix.Msg
    | FailingMsg PermissionMatrix.Msg
    | RefreshingMsg PermissionMatrix.Msg
    | StaleMsg PermissionMatrix.Msg
    | EmptyMsg PermissionMatrix.Msg
    | Retried
    | BigMsg PermissionMatrix.Msg
    | BigVirtualMsg PermissionMatrix.Msg
    | BigChanged (List (PermissionMatrix.Change Int Int))
    | ViewerPicked (Maybe User)
    | ApproveClicked
    | RejectClicked
    | ReturnClicked
    | ReasonTyped String
    | RejectConfirmed
    | RejectCancelled
    | Decided Verdict (Maybe String) Time.Posix
    | FlowFocused
    | FlowReset


init : ( Model, Cmd Msg )
init =
    ( { matrix = PermissionMatrix.init "access-matrix"
      , decisions = initialDecisions
      , saved = initialDecisions
      , refusals = Dict.empty
      , outcome = Nothing
      , readOnly = PermissionMatrix.init "access-read-only"
      , loading = PermissionMatrix.init "access-loading"
      , failing = PermissionMatrix.init "access-failing"
      , refreshing = PermissionMatrix.init "access-refreshing"
      , stale = PermissionMatrix.init "access-stale"
      , emptied = PermissionMatrix.init "access-empty"
      , retries = 0
      , big = PermissionMatrix.init "access-big"
      , bigVirtual = PermissionMatrix.init "access-big-virtual"
      , bigGrants = initialBig
      , viewer = Just Grace
      , users = initialDecisionsOfUsers
      , rejecting = False
      , reason = ""
      , deciding = False
      }
    , Cmd.none
    )



-- UPDATE


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        MatrixMsg inner ->
            let
                ( matrix, cmd ) =
                    PermissionMatrix.update inner model.matrix
            in
            ( { model | matrix = matrix }, Cmd.map MatrixMsg cmd )

        CellsChanged changes ->
            ( { model
                | decisions = List.foldl applyChange model.decisions changes

                -- a new change clears the refusal of its cell
                , refusals =
                    List.foldl
                        (\c -> Dict.remove ( roleKey (PermissionMatrix.changedRole c), permissionKey (PermissionMatrix.changedPermission c) ))
                        model.refusals
                        changes
                , outcome = Nothing
              }
            , Cmd.none
            )

        Save ->
            let
                -- what a save request sends: the cells counted above the grid
                changes =
                    PermissionMatrix.unsavedChanges (cellOf model.saved) (theMatrix model.decisions)

                refusals =
                    refusedBySave changes
            in
            if Dict.isEmpty refusals then
                ( { model
                    | saved = model.decisions
                    , refusals = Dict.empty
                    , outcome = Just ("Saved " ++ String.fromInt (List.length changes) ++ " changes (nothing leaves this demo).")
                  }
                , Cmd.none
                )

            else
                -- a refused save: the unsaved values stay, and the cells it named are marked
                ( { model | refusals = refusals, outcome = Just "Not saved: the marked cells were refused." }, Cmd.none )

        Discard ->
            ( { model | decisions = model.saved, refusals = Dict.empty, outcome = Just "Changes discarded." }, Cmd.none )

        ReadOnlyMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.readOnly
            in
            ( { model | readOnly = state }, Cmd.map ReadOnlyMsg cmd )

        LoadingMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.loading
            in
            ( { model | loading = state }, Cmd.map LoadingMsg cmd )

        FailingMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.failing
            in
            ( { model | failing = state }, Cmd.map FailingMsg cmd )

        RefreshingMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.refreshing
            in
            ( { model | refreshing = state }, Cmd.map RefreshingMsg cmd )

        StaleMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.stale
            in
            ( { model | stale = state }, Cmd.map StaleMsg cmd )

        EmptyMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.emptied
            in
            ( { model | emptied = state }, Cmd.map EmptyMsg cmd )

        Retried ->
            ( { model | retries = model.retries + 1 }, Cmd.none )

        BigMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.big
            in
            ( { model | big = state }, Cmd.map BigMsg cmd )

        BigVirtualMsg inner ->
            let
                ( state, cmd ) =
                    PermissionMatrix.update inner model.bigVirtual
            in
            ( { model | bigVirtual = state }, Cmd.map BigVirtualMsg cmd )

        BigChanged changes ->
            ( { model
                | bigGrants =
                    List.foldl
                        (\change grants ->
                            case Maybe.map PermissionMatrix.isGranted (PermissionMatrix.newAccess change) of
                                Just True ->
                                    Set.insert ( PermissionMatrix.changedRole change, PermissionMatrix.changedPermission change ) grants

                                _ ->
                                    Set.remove ( PermissionMatrix.changedRole change, PermissionMatrix.changedPermission change ) grants
                        )
                        model.bigGrants
                        changes
              }
            , Cmd.none
            )

        ViewerPicked user ->
            ( { model | viewer = user, rejecting = False }, Cmd.none )

        ApproveClicked ->
            -- the buttons are busy while the decision is on its way, so it cannot be sent twice
            ( { model | deciding = True }, answerLater (Decided Yes Nothing) )

        RejectClicked ->
            ( { model | rejecting = True, reason = "" }, Cmd.none )

        ReturnClicked ->
            -- an application asks what should change, as for a rejection; the demo sends a fixed note
            ( { model | rejecting = False, deciding = True }, answerLater (Decided Back (Just "Please attach the receipt.")) )

        ReasonTyped text ->
            ( { model | reason = text }, Cmd.none )

        RejectConfirmed ->
            ( { model | rejecting = False, deciding = True }, answerLater (Decided No (Just (String.trim model.reason))) )

        RejectCancelled ->
            ( { model | rejecting = False }, Cmd.none )

        Decided verdict comment time ->
            case model.viewer of
                Just user ->
                    ( { model
                        | users = Dict.insert (userKey user) { verdict = verdict, at = time, comment = comment } model.users
                        , deciding = False
                      }
                      -- the buttons that had focus leave with the decision
                    , Klar.focus creditNoteId FlowFocused
                    )

                Nothing ->
                    ( { model | deciding = False }, Cmd.none )

        FlowFocused ->
            ( model, Cmd.none )

        FlowReset ->
            ( { model | users = initialDecisionsOfUsers, rejecting = False, reason = "", deciding = False }, Cmd.none )


{-| The answer of the demo's server, a moment later, with the time of the decision.
-}
answerLater : (Time.Posix -> Msg) -> Cmd Msg
answerLater toMsg =
    Process.sleep 900
        |> Task.andThen (\_ -> Time.now)
        |> Task.perform toMsg


subscriptions : Model -> Sub Msg
subscriptions _ =
    Sub.none



-- VIEW


view : Config.Config -> Settings -> Locale -> Model -> Html Msg
view playground settings locale model =
    Doc.configuredPage playground
        { title = "Roles and approvals"
        , description = "A permission matrix for roles and an approval flow with approvers and status. The status of a flow is derived from the decisions, so what is drawn can never contradict them. The language switch in the top bar changes the built-in texts."
        }
        [ matrixSection playground settings locale model
        , approvalSection playground settings locale model
        ]


labelled : String -> Html msg -> Html msg
labelled name content =
    Html.div [ Attr.style "min-width" "0" ]
        [ Html.div [ Attr.style "margin-bottom" "var(--klar-space-1)" ] [ Text.mono name ]
        , content
        ]



-- MATRIX


{-| The server answered, but there is nothing to grant yet.
-}
emptyMatrix : Decisions -> PermissionMatrix.Matrix Role Permission
emptyMatrix decisions =
    PermissionMatrix.matrix
        { roles = []
        , roleKey = roleKey
        , permissions = []
        , permissionKey = permissionKey
        , cell = cellOf decisions
        }


{-| Data that was loaded an hour ago, and whose refresh failed a minute ago.
-}
oldData : a -> Remote.Remote a
oldData value =
    let
        loaded =
            Remote.refreshWith Remote.Loading (Ok value) (Time.millisToPosix (Time.posixToMillis Sample.now - 3600000))
    in
    Remote.refreshWith (Remote.refresh loaded) (Err (Remote.problem Remote.network)) (Time.millisToPosix (Time.posixToMillis Sample.now - 60000))


matrixSection : Config.Config -> Settings -> Locale -> Model -> Html Msg
matrixSection playground settings locale model =
    let
        changed =
            model.decisions /= model.saved
    in
    Doc.configuredSection playground
        [ "PermissionMatrix" ]
        "Permission matrix"
        "Roles are the columns and permissions the rows, in groups. A cell is granted, denied or inherited from another role. The values are the application's: it holds them, the matrix reports a click, a key press or a header checkbox as one message with a list of changes, and draws what the application gives back."
        [ Doc.configuredExample playground
            [ "PermissionMatrix" ]
            { title = "Roles that inherit, with Save and Discard"
            , description =
                Just "A dispatcher has what a picker has, and a supervisor what a dispatcher has, unless a cell says otherwise (dashed boxes with the source). Toggling an inherited cell overrides it (a small mark in its corner); toggling it back to what the parent says, the mark that appears under the pointer, or Delete or Backspace lets it inherit again, and the application only stores or removes what the change says. The administrator column is locked, with the reason under the grid. Cells that differ from the last save have a dot; the count and your buttons are above. A save that changes Manage users is refused, as a server would: the unsaved values stay, and each cell it named gets a warning mark and the reason (PermissionMatrix.refused), which is the cell's description and is written under the grid until the cell is changed again. Arrow keys, Home, End, Ctrl+Home, Ctrl+End, Page Up and Page Down move; Space or Enter toggles; the checkbox of a role or a permission grants or denies the whole line; Enter on a group row folds it."
            , code = Just matrixCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
                [ PermissionMatrix.view MatrixMsg
                    (Options.klarPermissionMatrix playground
                        (List.concat
                            [ Config.keep playground "PermissionMatrix" "onChange" (PermissionMatrix.onChange CellsChanged)
                            , Config.keep playground "PermissionMatrix" "saved" (PermissionMatrix.saved (cellOf model.saved))
                            , Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings))
                            , Config.keep playground "PermissionMatrix" "ariaLabel" (PermissionMatrix.ariaLabel "Permissions of the roles")
                            , Config.keep playground
                                "PermissionMatrix"
                                "toolbarActions"
                                (PermissionMatrix.toolbarActions
                                    [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "disabled" (Button.disabled (not changed)), Config.keep playground "Button" "onClick" (Button.onClick Discard) ])) "Discard"
                                    , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "primary" Button.primary, Config.keep playground "Button" "disabled" (Button.disabled (not changed)), Config.keep playground "Button" "onClick" (Button.onClick Save) ])) "Save"
                                    ]
                                )
                            ]
                        )
                    )
                    model.matrix
                    (refusedMatrix model.refusals model.decisions)
                , Text.caption (Maybe.withDefault "Toggle some cells, then save or discard." model.outcome)
                ]
            )
        , Doc.configuredExample playground
            [ "PermissionMatrix" ]
            { title = "Read-only and compact"
            , description = Just "Without onChange the cells show their state as an icon and a word and nothing can be changed, but the grid can still be moved through with the keys and the groups folded. The density is the one of the table."
            , code = Just readOnlyCode
            }
            (PermissionMatrix.view ReadOnlyMsg
                (Options.klarPermissionMatrix playground
                    (List.concat
                        [ Config.keep playground "PermissionMatrix" "density" (PermissionMatrix.density Theme.Compact)
                        , Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings))
                        , Config.keep playground "PermissionMatrix" "maxHeight" (PermissionMatrix.maxHeight 320)
                        ]
                    )
                )
                model.readOnly
                (theMatrix model.saved)
            )
        , Doc.configuredExample playground
            [ "PermissionMatrix" ]
            { title = "Loading, failing, empty, refreshing and old data"
            , description = Just "A skeleton in the shape of a grid, and the problem with a Try again button when it is worth trying again. An answer without roles or permissions is an empty grid, not an error. Data that is refreshed stays editable, dimmed and busy, and the focus stays on its cell; when the refresh failed, the grid says how old the data is, with Try again. The id of init is on the frame in every state, for Klar.focus after Try again."
            , code = Just remoteCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 360), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ labelled "Loading"
                    (PermissionMatrix.viewRemote LoadingMsg (Options.klarPermissionMatrix playground (List.concat [ Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings)) ])) model.loading Remote.Loading)
                , labelled ("Failure, tried again " ++ String.fromInt model.retries ++ " times")
                    (PermissionMatrix.viewRemote FailingMsg
                        (Options.klarPermissionMatrix playground (List.concat [ Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings)), Config.keep playground "PermissionMatrix" "onRetry" (PermissionMatrix.onRetry Retried) ]))
                        model.failing
                        (Remote.Failed (Remote.problem Remote.network))
                    )
                , labelled "Empty: no roles and no permissions"
                    (PermissionMatrix.viewRemote EmptyMsg
                        (Options.klarPermissionMatrix playground (List.concat [ Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings)) ]))
                        model.emptied
                        (Remote.Loaded (emptyMatrix model.saved))
                    )
                , labelled "Refreshing"
                    (PermissionMatrix.viewRemote RefreshingMsg
                        (Options.klarPermissionMatrix playground (List.concat [ Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings)), Config.keep playground "PermissionMatrix" "maxHeight" (PermissionMatrix.maxHeight 240) ]))
                        model.refreshing
                        (Remote.refresh (Remote.Loaded (theMatrix model.saved)))
                    )
                , labelled "Old data: the refresh failed"
                    (PermissionMatrix.viewRemote StaleMsg
                        (Options.klarPermissionMatrix playground
                            (List.concat
                                [ Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings))
                                , Config.keep playground "PermissionMatrix" "onRetry" (PermissionMatrix.onRetry Retried)
                                , Config.keep playground "PermissionMatrix" "maxHeight" (PermissionMatrix.maxHeight 240)
                                ]
                            )
                        )
                        model.stale
                        (oldData (theMatrix model.saved))
                    )
                ]
            )
        , Doc.configuredExample playground
            [ "PermissionMatrix" ]
            { title = "200 permissions by 25 roles"
            , description = Just "5 000 cells and 12 groups. Events are caught once on the grid, so no cell has a handler of its own, and each cell is drawn with Html.Lazy from a few plain values: an arrow key draws two cells again, a toggle the cells it changed. Filter, fold a group, or press the checkbox of a role: it acts on every permission that matches the filter, folded groups included."
            , code = Nothing
            }
            (PermissionMatrix.view BigMsg
                (Options.klarPermissionMatrix playground
                    (List.concat
                        [ Config.keep playground "PermissionMatrix" "onChange" (PermissionMatrix.onChange BigChanged)
                        , Config.keep playground "PermissionMatrix" "density" (PermissionMatrix.density Theme.Compact)
                        , Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings))
                        , Config.keep playground "PermissionMatrix" "maxHeight" (PermissionMatrix.maxHeight 420)
                        ]
                    )
                )
                model.big
                (bigMatrix model.bigGrants)
            )
        , Doc.configuredExample playground
            [ "PermissionMatrix" ]
            { title = "The same matrix, virtual"
            , description = Just "PermissionMatrix.virtual { rowHeight = 32, height = 420 } draws only the rows in view, so a key press or a toggle works on about 30 rows, not 200; use it above about 10 000 cells. The rows are 32 pixels high, the grid still says it has 213 rows, and the row with the focus stays drawn when you scroll away from it. It shares its grants with the matrix above."
            , code = Nothing
            }
            (PermissionMatrix.view BigVirtualMsg
                (Options.klarPermissionMatrix playground
                    (List.concat
                        [ Config.keep playground "PermissionMatrix" "onChange" (PermissionMatrix.onChange BigChanged)
                        , Config.keep playground "PermissionMatrix" "density" (PermissionMatrix.density Theme.Compact)
                        , Config.keep playground "PermissionMatrix" "settings" (PermissionMatrix.settings (Settings.withLocale locale settings))
                        , Config.keep playground "PermissionMatrix" "virtual" (PermissionMatrix.virtual { rowHeight = 32, height = 420 })
                        ]
                    )
                )
                model.bigVirtual
                (bigMatrix model.bigGrants)
            )
        ]



-- APPROVAL FLOW


viewerButton : Config.Config -> Model -> Maybe User -> Html Msg
viewerButton playground model choice =
    Options.buttonView playground
        (Options.klarButton playground
            (List.concat
                [ Config.keep playground "Button" "small" Button.small
                , Config.keep playground "Button" "pressed" (Button.pressed (model.viewer == choice))
                , Config.keep playground "Button" "onClick" (Button.onClick (ViewerPicked choice))
                ]
            )
        )
        (case choice of
            Just user ->
                userName user

            Nothing ->
                "Not signed in"
        )


flowAttributes : Config.Config -> Settings -> Locale -> Model -> List (ApprovalFlow.Attribute User Msg)
flowAttributes playground settings locale model =
    Options.klarApprovalFlow playground
        (List.concat
            [ Config.keep playground "ApprovalFlow" "viewer" (ApprovalFlow.viewer model.viewer)
            , Config.keep playground "ApprovalFlow" "onApprove" (ApprovalFlow.onApprove ApproveClicked)
            , Config.keep playground "ApprovalFlow" "onReturn" (ApprovalFlow.onReturn ReturnClicked)
            , Config.keep playground "ApprovalFlow" "onReject" (ApprovalFlow.onReject RejectClicked)
            , Config.keep playground "ApprovalFlow" "deciding" (ApprovalFlow.deciding model.deciding)
            , Config.keep playground "ApprovalFlow" "settings" (ApprovalFlow.settings (Settings.withNow Sample.now settings))
            , Config.keep playground "ApprovalFlow" "ariaLabel" (ApprovalFlow.ariaLabel "Approval of credit note 2024-117")
            , Config.keep playground "ApprovalFlow" "id" (ApprovalFlow.id creditNoteId)
            ]
        )


creditNoteId : String
creditNoteId =
    "credit-note-flow"


staticAttributes : Config.Config -> Settings -> Locale -> List (ApprovalFlow.Attribute User Msg)
staticAttributes playground settings locale =
    Options.klarApprovalFlow playground
        (List.concat
            [ Config.keep playground "ApprovalFlow" "settings" (ApprovalFlow.settings (Settings.withNow Sample.now settings))
            ]
        )


approvalSection : Config.Config -> Settings -> Locale -> Model -> Html Msg
approvalSection playground settings locale model =
    Doc.configuredSection playground
        [ "ApprovalFlow" ]
        "Approval flow"
        "The steps of an approval, each with the rule for its approvers (all of them, or any one) and a decision from each. Where each step stands, and the flow, is worked out from the decisions: an approval in an any step wins over rejections, a rejection in an all step wins over approvals, and a rejection leaves the later steps not reached. Pick who you are, and decide."
        [ Doc.configuredExample playground
            [ "ApprovalFlow" ]
            { title = "Credit note 2024-117"
            , description = Just "Choose a viewer. A pending approver of the current step gets Approve and Reject; while the decision is on its way (a moment here) the buttons are busy and keep the focus, then the flow takes it. Reject asks for a reason in a form of the application's own, and the reason is shown under the name. Only the approvers of the current step are pending; the others say not needed, not asked yet or not reached. The line above the steps says how far the current step is and is a polite live region."
            , code = Just flowCode
            }
            (Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 3) ]))
                [ Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2), Config.keep playground "Layout" "wrap" Layout.wrap, Config.keep playground "Layout" "alignCenter" Layout.alignCenter ]))
                    (Text.caption "You are:"
                        :: List.map (viewerButton playground model) [ Just Ada, Just Grace, Just Alan, Just Edsger, Just Barbara, Nothing ]
                        ++ [ Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "small" Button.small, Config.keep playground "Button" "ghost" Button.ghost, Config.keep playground "Button" "onClick" (Button.onClick FlowReset) ])) "Start again" ]
                    )
                , if model.rejecting then
                    rejectForm playground model

                  else
                    Html.text ""
                , ApprovalFlow.view personOf (flowAttributes playground settings locale model) (creditNote model.users)
                ]
            )
        , Doc.configuredExample playground
            [ "ApprovalFlow" ]
            { title = "The same flow, side by side"
            , description = Just "The horizontal layout for a wide, short strip. It is the same value, so deciding above changes it too. A row with many steps scrolls sideways."
            , code = Just "ApprovalFlow.view personOf [ ApprovalFlow.horizontal ] flow"
            }
            (ApprovalFlow.view personOf
                (ApprovalFlow.horizontal :: staticAttributes playground settings locale)
                (creditNote model.users)
            )
        , Doc.configuredExample playground
            [ "ApprovalFlow" ]
            { title = "Every status"
            , description = Just "A finance step that is overdue, a rejection after which the director is not reached, a request returned for changes by a deputy who decided for the approver (it waits for its author, it is not rejected), a flow in which an any step was approved by the second person, a board where two of three must approve (atLeast 2), and a flow without steps. Each status is an icon and words, never only a color."
            , code = Just statusCode
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 340), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ labelled "Overdue" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Purchase request, overdue" :: staticAttributes playground settings locale) lateRequest)
                , labelled "Rejected" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Purchase request, rejected" :: staticAttributes playground settings locale) rejectedRequest)
                , labelled "Overridden" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Purchase request, overridden by HR" :: staticAttributes playground settings locale) overriddenRequest)
                , labelled "Returned for changes, by a deputy" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Purchase request, returned for changes" :: staticAttributes playground settings locale) returnedRequest)
                , labelled "Approved" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Purchase request, approved" :: staticAttributes playground settings locale) approvedRequest)
                , labelled "Two of three" (ApprovalFlow.view personOf (ApprovalFlow.ariaLabel "Investment, two of three" :: staticAttributes playground settings locale) boardRequest)
                , labelled "No approval required" (ApprovalFlow.view personOf (ApprovalFlow.settings settings :: []) (ApprovalFlow.flow []))
                ]
            )
        , Doc.configuredExample playground
            [ "ApprovalFlow" ]
            { title = "Loading, failing, refreshing and old data"
            , description = Just "A skeleton of steps, and the problem with Try again. A flow that is refreshed stays, dimmed and busy; one whose refresh failed says how old it is, so nobody decides on an old state without knowing it."
            , code = Just "ApprovalFlow.viewRemote personOf [ ApprovalFlow.id \"approval\", ApprovalFlow.onRetry Reload ] (Remote.map toFlow model.approval)"
            }
            (Layout.grid (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "minColumn" (Layout.minColumn 340), Config.keep playground "Layout" "gap" (Layout.gap 4) ]))
                [ labelled "Loading" (ApprovalFlow.viewRemote personOf (staticAttributes playground settings locale) Remote.Loading)
                , labelled "Failure"
                    (ApprovalFlow.viewRemote personOf
                        (ApprovalFlow.onRetry Retried :: staticAttributes playground settings locale)
                        (Remote.Failed (Remote.problem Remote.timeout))
                    )
                , labelled "Empty: no approval required"
                    (ApprovalFlow.viewRemote personOf (staticAttributes playground settings locale) (Remote.Loaded (ApprovalFlow.flow [])))
                , labelled "Refreshing"
                    (ApprovalFlow.viewRemote personOf (staticAttributes playground settings locale) (Remote.refresh (Remote.Loaded approvedRequest)))
                , labelled "Old data: the refresh failed"
                    (ApprovalFlow.viewRemote personOf
                        (ApprovalFlow.onRetry Retried :: staticAttributes playground settings locale)
                        (oldData lateRequest)
                    )
                ]
            )
        ]


rejectForm : Config.Config -> Model -> Html Msg
rejectForm playground model =
    Layout.stack (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
        [ TextArea.view
            (Options.klarTextArea playground
                (List.concat
                    [ Config.keep playground "TextArea" "label" (TextArea.label "Reason for the rejection")
                    , Config.keep playground "TextArea" "id" (TextArea.id "access-reject-reason")
                    , Config.keep playground "TextArea" "required" TextArea.required
                    , Config.keep playground "TextArea" "rows" (TextArea.rows 2)
                    , Config.keep playground "TextArea" "value" (TextArea.value model.reason)
                    , Config.keep playground "TextArea" "onInput" (TextArea.onInput ReasonTyped)
                    ]
                )
            )
        , Layout.row (Options.klarLayout playground (List.concat [ Config.keep playground "Layout" "gap" (Layout.gap 2) ]))
            [ Options.buttonView playground
                (Options.klarButton playground
                    (List.concat
                        [ Config.keep playground "Button" "danger" Button.danger
                        , Config.keep playground "Button" "disabled" (Button.disabled (String.isEmpty (String.trim model.reason)))
                        , Config.keep playground "Button" "onClick" (Button.onClick RejectConfirmed)
                        ]
                    )
                )
                "Reject"
            , Options.buttonView playground (Options.klarButton playground (List.concat [ Config.keep playground "Button" "onClick" (Button.onClick RejectCancelled) ])) "Cancel"
            ]
        ]



-- CODE


matrixCode : String
matrixCode =
    """-- model: access : PermissionMatrix.State   (PermissionMatrix.init "role-matrix")
--        decisions, saved : what the application stores

PermissionMatrix.view MatrixMsg
    [ PermissionMatrix.onChange CellsChanged          -- without it: read-only
    , PermissionMatrix.saved (cellOf model.saved)     -- marks what differs
    , PermissionMatrix.toolbarActions [ discardButton, saveButton ]
    ]
    model.access
    (PermissionMatrix.matrix
        { roles =
            [ PermissionMatrix.role Picker "Picker"
            , PermissionMatrix.role Administrator "Administrator"
                |> PermissionMatrix.locked "Administrator always has every permission"
            ]
        , roleKey = Role.toString
        , permissions =
            [ PermissionMatrix.permission ViewOrders "View orders"
                |> PermissionMatrix.inGroup "Orders"
            ]
        , permissionKey = Permission.toString
        , cell = cellOf model.decisions
        }
    )

cellOf decisions role permission =
    PermissionMatrix.cell
        { own = Dict.get ( role, permission ) decisions |> Maybe.map PermissionMatrix.fromBool
        , inherited =
            parentOf role
                |> Maybe.map (inheritedFrom permission)   -- { access = ..., from = Just "Picker" }
        }

CellsChanged changes ->      -- one click or key, a list of one; a header checkbox, many
    ( { model | decisions = List.foldl store model.decisions changes }, Cmd.none )
    -- (and remove the refusals of the changed cells)

Saved (Err problem) ->       -- a refused save: keep the unsaved values, mark the cells it names
    ( { model | refusals = reasonsByCell problem }, Cmd.none )

-- in cellOf: cell |> PermissionMatrix.refused reason   for a cell in model.refusals

store change decisions =
    case PermissionMatrix.newAccess change of
        Just access -> Dict.insert (key change) (PermissionMatrix.isGranted access) decisions
        Nothing -> Dict.remove (key change) decisions   -- inherits again"""


readOnlyCode : String
readOnlyCode =
    """PermissionMatrix.view ReadOnlyMsg
    [ PermissionMatrix.density Compact, PermissionMatrix.maxHeight 320 ]
    model.readOnly
    (toMatrix model.saved)"""


remoteCode : String
remoteCode =
    """PermissionMatrix.viewRemote MatrixMsg
    [ PermissionMatrix.onChange CellsChanged
    , PermissionMatrix.onRetry Reload
    , PermissionMatrix.settings model.settings   -- the zone of "Old data from 14:05"
    ]
    model.access                                 -- PermissionMatrix.init "role-matrix"
    (Remote.map toMatrix model.grants)

Reload ->      -- "Try again" goes away while the grants load: the matrix takes the focus
    ( { model | grants = Remote.refresh model.grants }
    , Cmd.batch [ Api.loadGrants GrantsLoaded, Klar.focus "role-matrix" NoOp ]
    )

Save ->        -- the cells that have a dot, with the own access they have now
    ( model, Api.saveGrants (PermissionMatrix.unsavedChanges (cellOf model.saved) (toMatrix model.grants)) Saved )"""


flowCode : String
flowCode =
    """ApprovalFlow.view personOf
    [ ApprovalFlow.viewer (Just model.me)
    , ApprovalFlow.onApprove Approve
    , ApprovalFlow.onReturn AskWhatToChange  -- your own dialog; send what should change with the decision
    , ApprovalFlow.onReject AskWhy        -- your own dialog; send the reason with the decision
    , ApprovalFlow.deciding model.deciding  -- True while the request is on its way
    , ApprovalFlow.settings settings
    , ApprovalFlow.id "credit-note-flow"
    ]
    (ApprovalFlow.flow
        [ ApprovalFlow.step "Team lead" ApprovalFlow.all (approver ada) []
        , ApprovalFlow.step "Finance" ApprovalFlow.any (approver grace) [ approver alan ]
            |> ApprovalFlow.withDue deadline
        , ApprovalFlow.step "Director" ApprovalFlow.all (approver edsger) []
        ]
    )

-- the same answers, for a list or for the server
ApprovalFlow.isApproved (ApprovalFlow.status flow)   -- ask it, never match it
ApprovalFlow.currentStep flow                        -- Just 1
ApprovalFlow.pendingApprovers flow

-- the buttons leave with the decision, so give the focus to the flow in the same update
Decided ->
    ( { model | flow = record model.me model.flow }
    , Klar.focus "credit-note-flow" NoOp
    )"""


statusCode : String
statusCode =
    """List.map ApprovalFlow.stepIsSkipped (ApprovalFlow.stepStatuses flow)
--> [ False, False, True ]     -- a skipped step is shown as "Not reached"

ApprovalFlow.approved { at = Just time, comment = Just "Within budget." }
ApprovalFlow.rejected { at = Just time, comment = Just "The amount is wrong." }
ApprovalFlow.returned { at = Just time, comment = Just "Attach the receipt." }
ApprovalFlow.pending

-- a deputy decided for the approver: "Barbara Liskov for Grace Hopper"
ApprovalFlow.approver grace decision |> ApprovalFlow.decidedBy barbara"""
