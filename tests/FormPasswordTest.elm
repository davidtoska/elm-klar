module FormPasswordTest exposing (suite)

{-| `Spec.password` with `Form.passwordInput`, and the summary's timing: a
password is kept as typed (type, autocomplete, the show/hide button in both
languages, hidden when the values go out, never in the form's own text), and an
error summary that waits for a try instead of appearing when a field is left.
-}

import Expect
import Html exposing (Html)
import Html.Attributes
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale exposing (Locale)
import Klar.PasswordInput as PasswordInput
import Klar.Validate as Validate
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


type alias Fields =
    { email : Form.Field String
    , password : Form.Field String
    , confirm : Form.Field String
    }


type alias Values =
    { email : String
    , password : String
    , confirm : Maybe String
    }


form : Form.Form () Fields Values
form =
    Spec.define "account" Fields Values
        |> Spec.with (Spec.text "E-mail" |> Spec.serverKey "email" |> Spec.required |> Spec.rules [ Validate.email ])
        |> Spec.with (Spec.password "Password" |> Spec.required |> Spec.rules [ Validate.minLength 12 ])
        |> Spec.with (Spec.password "Repeat password")
        |> Spec.checkFields
            (\_ fs state ->
                if Form.get fs.confirm state /= "" && Form.get fs.confirm state /= Form.get fs.password state then
                    [ Form.problem fs.confirm "The passwords do not match" ]

                else
                    []
            )
        |> Spec.build


f : Fields
f =
    Form.fields form


secret : String
secret =
    "hunter2xyz-secret"


bound : Locale -> Form.State () -> Form.View Form.Msg
bound locale state =
    Form.bind locale identity form state


drawn : Form.Field String -> Form.State () -> Html Form.Msg
drawn field state =
    Form.passwordInput (bound Locale.en state) field []


{-| Sends an event to an element of a drawn control and runs the form's
update on the message that comes back.
-}
fireAt : (Form.State () -> Html Form.Msg) -> List Selector.Selector -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
fireAt draw selector event state =
    draw state
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update form msg state |> Tuple.first)
        |> Result.withDefault state


typeInto : Form.Field String -> String -> Form.State () -> Form.State ()
typeInto field text =
    fireAt (drawn field) [ Selector.tag "input" ] (Event.input text)


leave : Form.Field String -> Form.State () -> Form.State ()
leave field =
    fireAt (drawn field) [ Selector.tag "input" ] Event.blur


toggle : Form.Field String -> Form.State () -> Form.State ()
toggle field =
    fireAt (drawn field) [ Selector.class "klar-password__toggle" ] Event.click


typePassword : String -> Form.State () -> Form.State ()
typePassword =
    typeInto f.password


typeEmail : String -> Form.State () -> Form.State ()
typeEmail text =
    fireAt (\s -> Form.textInput (bound Locale.en s) f.email []) [ Selector.tag "input" ] (Event.input text)


leaveEmail : Form.State () -> Form.State ()
leaveEmail =
    fireAt (\s -> Form.textInput (bound Locale.en s) f.email []) [ Selector.tag "input" ] Event.blur


inputOf : Html Form.Msg -> Query.Single Form.Msg
inputOf html =
    html |> Query.fromHtml |> Query.find [ Selector.tag "input" ]


isShownAsText : Form.Field String -> Form.State () -> Expect.Expectation
isShownAsText field state =
    drawn field state |> inputOf |> Query.has [ Selector.attribute (Html.Attributes.type_ "text") ]


isHidden : Form.Field String -> Form.State () -> Expect.Expectation
isHidden field state =
    drawn field state |> inputOf |> Query.has [ Selector.attribute (Html.Attributes.type_ "password") ]


summaryOf : Form.State () -> Query.Single Form.Msg
summaryOf state =
    Form.summary (bound Locale.en state) |> Query.fromHtml


hasSummary : Form.State () -> Expect.Expectation
hasSummary state =
    summaryOf state |> Query.has [ Selector.id "account--summary" ]


hasNoSummary : Form.State () -> Expect.Expectation
hasNoSummary state =
    summaryOf state |> Query.hasNot [ Selector.id "account--summary" ]


short : Form.State ()
short =
    Form.init form |> typePassword "short"


valid : Form.State ()
valid =
    Form.init form |> typeEmail "admin@example.com" |> typePassword "correct horse battery"



-- A FORM WITH STEPS


type Step
    = Account
    | Profile


type alias StepFields =
    { password : Form.Field String
    , name : Form.Field String
    }


type alias StepValues =
    { password : String
    , name : String
    }


wizard : Form.Form Step StepFields StepValues
wizard =
    Spec.define "signup" StepFields StepValues
        |> Spec.step Account (\_ -> "Account")
        |> Spec.with (Spec.password "Password" |> Spec.required)
        |> Spec.step Profile (\_ -> "Profile")
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.build


wf : StepFields
wf =
    Form.fields wizard


wizardStep : (Form.View Form.Msg -> Html Form.Msg) -> List Selector.Selector -> ( String, Encode.Value ) -> Form.State Step -> Form.State Step
wizardStep draw selector event state =
    draw (Form.bind Locale.en identity wizard state)
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update wizard msg state |> Tuple.first)
        |> Result.withDefault state


wizardSummary : Form.State Step -> Query.Single Form.Msg
wizardSummary state =
    Form.summary (Form.bind Locale.en identity wizard state) |> Query.fromHtml



-- A FORM WITH ROWS


type alias MemberFields =
    { email : Form.Field String }


type alias TeamFields =
    { team : Form.Field String
    , members : Form.Field (Form.Rows MemberFields)
    }


type alias TeamValues =
    { team : String
    , members : List String
    }


teamForm : Form.Form () TeamFields TeamValues
teamForm =
    Spec.define "team" TeamFields TeamValues
        |> Spec.with (Spec.text "Team" |> Spec.required)
        |> Spec.with
            (Spec.rows { label = "Members", item = \_ -> "Member" }
                (Spec.define "member" MemberFields identity
                    |> Spec.with (Spec.text "Email" |> Spec.required)
                    |> Spec.build
                )
            )
        |> Spec.build


tf : TeamFields
tf =
    Form.fields teamForm


teamEvent : (Form.View Form.Msg -> Html Form.Msg) -> List Selector.Selector -> ( String, Encode.Value ) -> Form.State () -> Form.State ()
teamEvent draw selector event state =
    draw (Form.bind Locale.en identity teamForm state)
        |> Query.fromHtml
        |> Query.find selector
        |> Event.simulate event
        |> Event.toResult
        |> Result.map (\msg -> Form.update teamForm msg state |> Tuple.first)
        |> Result.withDefault state


teamSummary : Form.State () -> Query.Single Form.Msg
teamSummary state =
    Form.summary (Form.bind Locale.en identity teamForm state) |> Query.fromHtml


suite : Test
suite =
    describe "Spec.password, Form.passwordInput and the summary"
        [ passwordField
        , keptAsTyped
        , hiddenWhenSent
        , neverAsText
        , summaryTiming
        ]


passwordField : Test
passwordField =
    describe "the password field"
        [ test "is type=password with the form's id and new-password by default" <|
            \_ ->
                drawn f.password (Form.init form)
                    |> inputOf
                    |> Query.has
                        [ Selector.attribute (Html.Attributes.type_ "password")
                        , Selector.id (Form.domId f.password)
                        , Selector.attribute (Html.Attributes.attribute "autocomplete" "new-password")
                        ]
        , test "PasswordInput.currentPassword from the application wins" <|
            \_ ->
                Form.passwordInput (bound Locale.en (Form.init form)) f.password [ PasswordInput.currentPassword ]
                    |> inputOf
                    |> Query.has [ Selector.attribute (Html.Attributes.attribute "autocomplete" "current-password") ]
        , test "the show/hide button is named in the language of bind" <|
            \_ ->
                let
                    named locale name =
                        Form.passwordInput (bound locale (Form.init form)) f.password []
                            |> Query.fromHtml
                            |> Query.find [ Selector.class "klar-password__toggle" ]
                            |> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-label" name) ]
                in
                Expect.all [ \_ -> named Locale.en "Show password", \_ -> named Locale.nb "Vis passord" ] ()
        , test "the button shows the password, and the form keeps it shown" <|
            \_ ->
                Form.init form
                    |> typePassword secret
                    |> toggle f.password
                    |> Expect.all
                        [ isShownAsText f.password
                        , drawn f.password
                            >> Query.fromHtml
                            >> Query.find [ Selector.class "klar-password__toggle" ]
                            >> Query.has [ Selector.attribute (Html.Attributes.attribute "aria-label" "Hide password") ]
                        ]
        , test "two password fields are shown and hidden on their own" <|
            \_ ->
                Form.init form
                    |> typePassword secret
                    |> typeInto f.confirm secret
                    |> toggle f.confirm
                    |> Expect.all [ isHidden f.password, isShownAsText f.confirm ]
        , test "set keeps a shown password shown, revert hides it" <|
            \_ ->
                let
                    shown =
                        Form.init form |> typePassword secret |> toggle f.password
                in
                Expect.all
                    [ \_ -> shown |> Form.set f.password "another one" |> isShownAsText f.password
                    , \_ -> shown |> Form.revert form |> isHidden f.password
                    ]
                    ()
        , test "a text field given to passwordInput draws an error, not a password" <|
            \_ ->
                drawn f.email (Form.init form)
                    |> Query.fromHtml
                    |> Query.hasNot [ Selector.attribute (Html.Attributes.type_ "password") ]
        ]


keptAsTyped : Test
keptAsTyped =
    describe "a password is kept as typed"
        [ test "spaces at either end survive get and toValues" <|
            \_ ->
                let
                    state =
                        Form.init form |> typeEmail "admin@example.com" |> typePassword " secret passphrase  "
                in
                ( Form.get f.password state, Form.toValues Locale.en form state |> Result.map .password )
                    |> Expect.equal ( " secret passphrase  ", Ok " secret passphrase  " )
        , test "submit sends the password as typed" <|
            \_ ->
                Form.init form
                    |> typeEmail "admin@example.com"
                    |> typePassword " secret passphrase  "
                    |> Form.submit Locale.en form
                    |> .request
                    |> Maybe.map (.values >> .password)
                    |> Expect.equal (Just " secret passphrase  ")
        , test "a password of only spaces is blank: required says so" <|
            \_ ->
                let
                    spaces =
                        Form.init form |> typeEmail "admin@example.com" |> typePassword "   " |> leave f.password
                in
                Form.problemText (bound Locale.en spaces) f.password
                    |> Expect.equal (Just "Required")
        , test "an optional password left empty is Nothing" <|
            \_ ->
                valid
                    |> Form.toValues Locale.en form
                    |> Result.map .confirm
                    |> Expect.equal (Ok Nothing)
        ]


hiddenWhenSent : Test
hiddenWhenSent =
    describe "a shown password is hidden when the values go out"
        [ test "submit" <|
            \_ ->
                valid
                    |> toggle f.password
                    |> Form.submit Locale.en form
                    |> .state
                    |> isHidden f.password
        , test "a submit with problems leaves it shown" <|
            \_ ->
                short
                    |> toggle f.password
                    |> Form.submit Locale.en form
                    |> .state
                    |> isShownAsText f.password
        , test "the save of advance on the last step" <|
            \_ ->
                let
                    shown =
                        Form.init wizard
                            |> wizardStep (\v -> Form.passwordInput v wf.password []) [ Selector.tag "input" ] (Event.input "a long passphrase")
                            |> wizardStep (\v -> Form.passwordInput v wf.password []) [ Selector.class "klar-password__toggle" ] Event.click
                            |> Form.set wf.name "Ada"

                    next =
                        Form.goTo wizard Profile shown |> Tuple.first |> Form.advance wizard
                in
                Expect.all
                    [ \_ -> next.submit |> Maybe.map .password |> Expect.equal (Just "a long passphrase")
                    , \_ ->
                        Form.passwordInput (Form.bind Locale.en identity wizard next.state) wf.password []
                            |> inputOf
                            |> Query.has [ Selector.attribute (Html.Attributes.type_ "password") ]
                    ]
                    ()
        ]


neverAsText : Test
neverAsText =
    describe "the value is in no text the form draws or gives"
        [ test "a server problem on the password" <|
            \_ ->
                let
                    state =
                        Form.init form
                            |> typePassword secret
                            |> Form.rejected [ Form.problem f.password "Too common" ] form
                            |> Tuple.first
                in
                Expect.all
                    [ \_ -> summaryOf state |> Query.has [ Selector.text "Password: Too common" ]
                    , \_ -> summaryOf state |> Query.hasNot [ Selector.containing [ Selector.text secret ] ]
                    , \_ -> Form.problems Locale.en form state |> List.any (\p -> String.contains secret (p.label ++ p.message)) |> Expect.equal False
                    , \_ -> Form.problemText (bound Locale.en state) f.password |> Expect.equal (Just "Too common")
                    ]
                    ()
        , test "passwords that do not match: the label and the message, not the values" <|
            \_ ->
                let
                    state =
                        Form.init form
                            |> typeEmail "admin@example.com"
                            |> typePassword secret
                            |> typeInto f.confirm "hunter2xyz-other"
                            |> Form.submit Locale.en form
                            |> .state
                in
                Expect.all
                    [ \_ -> summaryOf state |> Query.has [ Selector.text "Repeat password: The passwords do not match" ]
                    , \_ -> Form.problems Locale.en form state |> List.any (\p -> String.contains "hunter2" (p.label ++ p.message)) |> Expect.equal False
                    ]
                    ()
        ]


summaryTiming : Test
summaryTiming =
    describe "the error summary waits for a try"
        [ test "leaving a field with a problem shows it at the field, not in the summary" <|
            \_ ->
                let
                    left =
                        leave f.password short
                in
                Expect.all
                    [ \_ -> Form.problemText (bound Locale.en left) f.password |> Expect.equal (Just "Must be at least 12 characters")
                    , \_ -> hasNoSummary left
                    ]
                    ()
        , test "a submit puts the summary above the fields" <|
            \_ ->
                let
                    submitted =
                        leave f.password short |> Form.submit Locale.en form |> .state
                in
                Expect.all
                    [ \_ -> hasSummary submitted
                    , \_ -> summaryOf submitted |> Query.has [ Selector.text "Password: Must be at least 12 characters" ]
                    ]
                    ()
        , test "while the summary shows, a field left with a problem joins it" <|
            \_ ->
                Form.init form
                    |> typeEmail "admin@example.com"
                    |> Form.submit Locale.en form
                    |> .state
                    |> typeEmail "not an address"
                    |> leaveEmail
                    |> summaryOf
                    |> Query.has [ Selector.text "E-mail: Invalid email address" ]
        , test "once every problem is fixed, a later blur does not bring the summary back" <|
            \_ ->
                Form.init form
                    |> Form.submit Locale.en form
                    |> .state
                    |> typeEmail "admin@example.com"
                    |> typePassword "correct horse battery"
                    |> typeEmail "not an address"
                    |> leaveEmail
                    |> Expect.all
                        [ hasNoSummary
                        , \s -> Form.problemText (bound Locale.en s) f.email |> Expect.notEqual Nothing
                        ]
        , test "after a successful save a blur does not bring the summary back" <|
            \_ ->
                let
                    tried =
                        Form.init form |> Form.submit Locale.en form |> .state

                    sent =
                        tried |> typeEmail "admin@example.com" |> typePassword "correct horse battery" |> Form.submit Locale.en form
                in
                case sent.request of
                    Just request ->
                        Form.finish request.ticket (Ok "Saved") form sent.state
                            |> Tuple.first
                            |> typeEmail "not an address"
                            |> leaveEmail
                            |> Expect.all
                                [ hasNoSummary
                                , \s -> Form.problemText (bound Locale.en s) f.email |> Expect.equal (Just "Invalid email address")
                                ]

                    Nothing ->
                        Expect.fail "the valid form sent nothing"
        , test "markClean keeps the tried steps: an autosave does not hide the summary" <|
            \_ ->
                Form.init form
                    |> Form.submit Locale.en form
                    |> .state
                    |> Form.markClean
                    |> hasSummary
        , test "a row added after a try, left empty once the old problem is fixed, brings no summary" <|
            \_ ->
                let
                    tried =
                        Form.init teamForm |> Form.submit Locale.en teamForm |> .state

                    added =
                        tried
                            |> teamEvent (\v -> Form.addRow v tf.members [] "Add member") [ Selector.tag "button" ] Event.click
                            |> teamEvent (\v -> Form.textInput v tf.team []) [ Selector.tag "input" ] (Event.input "Warehouse")

                    left =
                        case Form.rowFields tf.members added of
                            [ row ] ->
                                teamEvent (\v -> Form.textInput v row.email []) [ Selector.tag "input" ] Event.blur added

                            _ ->
                                added
                in
                Expect.all
                    [ \_ -> Form.rowFields tf.members left |> List.length |> Expect.equal 1
                    , \_ -> teamSummary tried |> Query.has [ Selector.text "Team: Required" ]
                    , \_ -> teamSummary left |> Query.hasNot [ Selector.id "team--summary" ]
                    , \_ ->
                        Form.problems Locale.en teamForm left
                            |> List.map .message
                            |> Expect.equal [ "Required" ]
                    ]
                    ()
        , test "a refusal from answered shows at the field and joins the summary after a try" <|
            \_ ->
                let
                    refused =
                        Form.init form
                            |> typeEmail "taken@example.com"
                            |> Form.awaiting f.email
                            |> Form.answered f.email "taken@example.com" (Err "This address is taken.")
                in
                Expect.all
                    [ \_ -> Form.problemText (bound Locale.en refused) f.email |> Expect.equal (Just "This address is taken.")
                    , \_ -> hasNoSummary refused
                    , \_ -> Form.submit Locale.en form refused |> .state |> summaryOf |> Query.has [ Selector.text "E-mail: This address is taken." ]
                    ]
                    ()
        , test "rejected lists the server's problems without an earlier try" <|
            \_ ->
                valid
                    |> Form.rejected [ Form.problem f.email "Already registered" ] form
                    |> Tuple.first
                    |> summaryOf
                    |> Query.has [ Selector.text "E-mail: Already registered" ]
        , test "a refused finish lists the server's problems" <|
            \_ ->
                case (Form.submit Locale.en form valid).request of
                    Just request ->
                        Form.finish request.ticket (Err (Submission.Rejected [ { field = "email", message = "Already registered" } ])) form (Form.submit Locale.en form valid).state
                            |> Tuple.first
                            |> summaryOf
                            |> Query.has [ Selector.text "E-mail: Already registered" ]

                    Nothing ->
                        Expect.fail "the valid form sent nothing"
        , test "advance with problems lists only the problems of its step" <|
            \_ ->
                let
                    next =
                        Form.init wizard
                            |> wizardStep (\v -> Form.textInput v wf.name []) [ Selector.tag "input" ] Event.blur
                            |> Form.advance wizard
                in
                Expect.all
                    [ \_ -> wizardSummary next.state |> Query.has [ Selector.text "Password: Required" ]
                    , \_ -> wizardSummary next.state |> Query.hasNot [ Selector.text "Name: Required" ]
                    ]
                    ()
        ]
