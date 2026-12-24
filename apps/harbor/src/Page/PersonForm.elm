module Page.PersonForm exposing (Fields, Mode(..), Values, command, fields, fill, form, serverFields, status, toSubmission, view)

{-| The forms of the People page (H25) as one declaration: a mode shows the fields its command
takes, so adding a person and changing a role ask for the role in the same way. The reason is
asked for every change and is kept in the audit log.
-}

import Api exposing (Failure)
import Api.Admin exposing (Named, Options, Person)
import Context exposing (Context)
import Copy.Admin as T
import Html exposing (Html)
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Money as Money exposing (Money)
import Klar.PasswordInput as PasswordInput
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Klar.TextInput as TextInput
import Klar.Validate as Validate


type Mode
    = Invite
    | ChangeRole
    | SetLimit
    | SetWarehouses
    | Deactivate
    | Reactivate


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , password : Form.Field String
    , role : Form.Field (Maybe String)
    , customer : Form.Field (Maybe String)
    , supplier : Form.Field (Maybe String)
    , unlimited : Form.Field Bool
    , limit : Form.Field (Maybe Money)
    , reason : Form.Field String
    }


type alias Values =
    { name : Maybe String
    , email : Maybe String
    , password : Maybe String
    , role : Maybe String
    , customer : Maybe String
    , supplier : Maybe String
    , unlimited : Bool
    , limit : Maybe Money
    , reason : Maybe String
    }


form : Mode -> Form.Form () Fields Values
form mode =
    let
        when shown field builder =
            builder |> Spec.shownWhen shown field |> Spec.requiredWhen shown field

        inviting _ _ =
            mode == Invite

        choosing _ _ =
            mode == Invite || mode == ChangeRole

        roleIs role handles state =
            choosing handles state && Form.get handles.role state == Just role

        approving handles state =
            mode == SetLimit || (mode == Invite && List.member (Form.get handles.role state) (List.map Just [ "commercial", "finance", "manager" ]))
    in
    Spec.define "person" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label T.name |> Spec.serverKey "name")
        |> Spec.with (Spec.text "Email" |> Spec.label T.email |> Spec.serverKey "email" |> Spec.rules [ Validate.email ])
        |> Spec.with (Spec.password "First password" |> Spec.label T.password |> Spec.serverKey "password" |> Spec.rule longEnough passwordProblem)
        |> Spec.with (Spec.choice Ids.string "Role" |> Spec.label T.role |> Spec.serverKey "role")
        |> Spec.with (Spec.choice Ids.string "Customer" |> Spec.label T.customer |> Spec.serverKey "customer")
        |> Spec.with (Spec.choice Ids.string "Supplier" |> Spec.label T.supplier |> Spec.serverKey "supplier")
        |> Spec.with (Spec.toggle "May approve any amount" |> Spec.label T.unlimited |> Spec.serverKey "unlimited")
        |> Spec.with (Spec.money Money.nok "Largest total to approve" |> Spec.label T.amount |> Spec.serverKey "limit" |> Spec.minMoney (Money.zero Money.nok))
        |> Spec.with (Spec.text "Reason" |> Spec.label T.reason |> Spec.serverKey "reason")
        |> when inviting .name
        |> when inviting .email
        |> when inviting .password
        |> when choosing .role
        |> when (roleIs "customer") .customer
        |> when (roleIs "supplier") .supplier
        |> Spec.shownWhen approving .unlimited
        |> when (\handles state -> approving handles state && not (Form.get handles.unlimited state)) .limit
        |> when (\_ _ -> mode /= Invite) .reason
        |> Spec.build


longEnough : Maybe String -> Bool
longEnough password =
    password |> Maybe.map (\text -> String.length text >= 12) |> Maybe.withDefault True


passwordProblem : Locale -> String
passwordProblem locale =
    Locale.pick locale { en = "Use at least 12 characters", nb = "Bruk minst 12 tegn" }


fields : Fields
fields =
    Form.fields (form Invite)


{-| The form of a mode with what the person has now.
-}
fill : Mode -> Maybe Person -> Form.State ()
fill mode who =
    let
        empty =
            Form.init (form mode)
    in
    case who of
        Nothing ->
            empty

        Just person ->
            empty
                |> Form.set fields.role (Just person.role)
                |> Form.set
                    (if person.role == "supplier" then
                        fields.supplier

                     else
                        fields.customer
                    )
                    (if person.scope == "" then
                        Nothing

                     else
                        Just person.scope
                    )
                |> Form.set fields.unlimited (person.approves && person.limit == Nothing)
                |> Form.set fields.limit (Maybe.andThen (Money.fromMinor Money.nok) person.limit)
                |> Form.markClean


{-| The server's command for a mode.
-}
command : Mode -> String
command mode =
    case mode of
        Invite ->
            "create"

        ChangeRole ->
            "change-role"

        SetLimit ->
            "set-limit"

        SetWarehouses ->
            "set-warehouses"

        Deactivate ->
            "revoke"

        Reactivate ->
            "restore"


serverFields : Mode -> List String -> Values -> List ( String, String )
serverFields mode warehouses values =
    let
        text name value =
            ( name, Maybe.withDefault "" value )

        limit =
            if values.unlimited then
                ( "limit", "none" )

            else
                ( "limit", values.limit |> Maybe.map (Money.toMinor >> String.fromInt) |> Maybe.withDefault "" )

        scope =
            ( "scope", [ values.customer, values.supplier ] |> List.filterMap identity |> List.head |> Maybe.withDefault "" )

        reason =
            text "reason" values.reason
    in
    List.filter (\( _, value ) -> value /= "")
        (case mode of
            Invite ->
                [ text "name" values.name, text "email" values.email, text "password" values.password, text "role" values.role, scope, limit ]

            ChangeRole ->
                [ text "role" values.role, scope, reason ]

            SetLimit ->
                [ limit, reason ]

            SetWarehouses ->
                [ ( "warehouses", String.join "," warehouses ), reason ]

            _ ->
                [ reason ]
        )


{-| The server has one `scope`; the form has a field for each kind.
-}
toSubmission : Values -> Failure -> Submission.Error
toSubmission values failure =
    case Api.toSubmission failure of
        Submission.Rejected problems ->
            Submission.Rejected
                (List.map
                    (\problem ->
                        if problem.field == "scope" then
                            { problem | field = Maybe.withDefault "role" values.role }

                        else
                            problem
                    )
                    problems
                )

        other ->
            other


{-| The fields of the mode; the page draws the dialog around them. `extra` stands before the reason.
-}
view : Context -> (Form.Msg -> msg) -> Remote Options -> Mode -> Html msg -> Form.State () -> List (Html msg)
view ctx toMsg options mode extra state =
    let
        locale =
            ctx.locale

        v =
            Form.bind locale toMsg (form mode) state

        named read =
            Remote.map (read >> List.map (\( id, name ) -> Select.option id name)) options

        pairs : List Named -> List ( String, String )
        pairs =
            List.map (\n -> ( n.id, n.name ))
    in
    [ Form.summary v
    , FormLayout.grid 1
        [ Form.textInput v fields.name [ TextInput.maxLength 80 ]
        , Form.textInput v fields.email []
        , Form.passwordInput v fields.password [ PasswordInput.hint (T.passwordHint locale), PasswordInput.newPassword ]
        , Form.select v fields.role (named (.roles >> List.map (\r -> ( r, T.roleName locale r )))) []
        , Form.select v fields.customer (named (.customers >> pairs)) []
        , Form.select v fields.supplier (named (.suppliers >> pairs)) []
        , Form.checkbox v fields.unlimited []
        , Form.moneyInput v fields.limit []
        , extra
        , Form.textInput v fields.reason [ TextInput.hint (T.reasonHint locale) ]
        ]
    ]


{-| How the save goes, for the foot of the dialog; the problems of fields are in the summary of `view`.
-}
status : Context -> msg -> Form.State () -> Html msg
status ctx retry state =
    Submission.view [ FormLayout.onRetry retry, FormLayout.settings ctx.settings ] (Form.submission state)
