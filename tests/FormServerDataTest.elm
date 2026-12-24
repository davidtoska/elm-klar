module FormServerDataTest exposing (suite)

{-| Data that comes from a server into `Klar.Form`: row keys counted from 1
(`Spec.serverRowsFromOne`), an identifier loaded from the server that fails its
mask (`Spec.masked`), and an account that is a Norwegian account number or an
IBAN, as two masked fields of which one is shown (the recipe in
website/RECIPES.md).
-}

import Expect
import Html exposing (Html)
import Html.Attributes as Attr
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Ids as Ids exposing (Ids)
import Klar.Locale as Locale
import Klar.MaskedInput as MaskedInput
import Test exposing (Test, describe, test)
import Test.Html.Event as Event
import Test.Html.Query as Query
import Test.Html.Selector as Selector


suite : Test
suite =
    describe "server data in a form"
        [ rowsFromOne
        , loadedIdentifier
        , accountOrIban
        ]



-- ROW KEYS COUNTED FROM 1


type alias ContactFields =
    { phone : Form.Field String }


type alias Contact =
    { phone : String }


contactForm : Form.Form () ContactFields Contact
contactForm =
    Spec.define "contact" ContactFields Contact
        |> Spec.with (Spec.text "Phone" |> Spec.required)
        |> Spec.build


type alias LineFields =
    { amount : Form.Field (Maybe Float) }


type alias Line =
    { amount : Maybe Float }


lineForm : Form.Form () LineFields Line
lineForm =
    Spec.define "line" LineFields Line
        |> Spec.with (Spec.number "Amount")
        |> Spec.build


type alias EmployeeFields =
    { name : Form.Field String
    , contacts : Form.Field (Form.Rows ContactFields)
    , lines : Form.Field (Form.Rows LineFields)
    }


type alias Employee =
    { name : String
    , contacts : List Contact
    , lines : List Line
    }


employeeForm : Form.Form () EmployeeFields Employee
employeeForm =
    Spec.define "employee" EmployeeFields Employee
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with
            (Spec.rows { label = "Emergency contacts", item = \_ -> "Contact" } contactForm
                |> Spec.serverKey "contacts"
                |> Spec.serverRowsFromOne
                |> Spec.atLeast 1
                |> Spec.withMessage (\_ -> "Add a contact")
            )
        |> Spec.with (Spec.rows { label = "Lines", item = \_ -> "Line" } lineForm)
        |> Spec.build


e : EmployeeFields
e =
    Form.fields employeeForm


{-| A valid employee with three contacts and two lines.
-}
employee : Form.State ()
employee =
    Form.init employeeForm
        |> Form.set e.name "Kari"
        |> Form.fillRows e.contacts (\phone row -> Form.set row.phone phone) [ "11111111", "22222222", "33333333" ]
        |> Form.fillRows e.lines (\amount row -> Form.set row.amount (Just amount)) [ 10, 20 ]


phoneIds : List String
phoneIds =
    Form.rowFields e.contacts employee |> List.map (\row -> Form.domId row.phone)


amountIds : List String
amountIds =
    Form.rowFields e.lines employee |> List.map (\row -> Form.domId row.amount)


rejectedAt : List String -> List String
rejectedAt keys =
    Form.rejected (List.map (\key -> { field = key, label = "", message = "Not a phone number", step = Nothing }) keys) employeeForm employee
        |> Tuple.first
        |> Form.problems Locale.en employeeForm
        |> List.map .field


rowsFromOne : Test
rowsFromOne =
    describe "Spec.serverRowsFromOne"
        [ test "the employee starts valid, with three contacts" <|
            \_ ->
                Expect.all
                    [ \_ -> Form.problems Locale.en employeeForm employee |> Expect.equal []
                    , \_ -> List.length phoneIds |> Expect.equal 3
                    ]
                    ()
        , test "contacts.1.phone is the first row's phone, contacts.3.phone the third's" <|
            \_ ->
                rejectedAt [ "contacts.1.phone", "contacts.3.phone" ]
                    |> Expect.equal (List.take 1 phoneIds ++ List.drop 2 phoneIds)
        , test "the label of the problem names the row by its place" <|
            \_ ->
                Form.rejected [ { field = "contacts.2.phone", label = "", message = "Not a phone number", step = Nothing } ] employeeForm employee
                    |> Tuple.first
                    |> Form.problems Locale.en employeeForm
                    |> List.map .label
                    |> Expect.equal [ "Contact 2, Phone" ]
        , test "0 and a position past the last row name no field and stay in the summary" <|
            \_ ->
                let
                    state =
                        Form.rejected
                            [ { field = "contacts.0.phone", label = "", message = "Zero is no place", step = Nothing }
                            , { field = "contacts.4.phone", label = "", message = "No fourth contact", step = Nothing }
                            ]
                            employeeForm
                            employee
                            |> Tuple.first
                in
                Expect.all
                    [ \_ -> Form.problems Locale.en employeeForm state |> Expect.equal []
                    , \_ ->
                        Form.summary (Form.bind Locale.en identity employeeForm state)
                            |> Query.fromHtml
                            |> Expect.all
                                [ Query.has [ Selector.text "Zero is no place" ]
                                , Query.has [ Selector.text "No fourth contact" ]
                                ]
                    ]
                    ()
        , test "a position with a leading zero or a sign names no row" <|
            \_ ->
                rejectedAt [ "contacts.01.phone", "contacts.-1.phone", "contacts.+1.phone" ]
                    |> Expect.equal []
        , test "a whole dotted server key wins over a path into a group with the flag" <|
            \_ ->
                Form.rejected [ { field = "contacts.1.phone", label = "", message = "Not a phone number", step = Nothing } ] backupForm backup
                    |> Tuple.first
                    |> Form.problems Locale.en backupForm
                    |> List.map .field
                    |> Expect.equal [ Form.domId b.backupPhone ]
        , test "a group without it still counts from 0" <|
            \_ ->
                rejectedAt [ "lines.0.amount", "lines.1.amount" ]
                    |> Expect.equal amountIds
        , test "finish places a 422 key counted from 1" <|
            \_ ->
                let
                    attempt =
                        Form.submit Locale.en employeeForm employee
                in
                case attempt.request of
                    Just request ->
                        Form.finish request.ticket (Err (Submission.Rejected [ { field = "contacts.2.phone", message = "Not a phone number" } ])) employeeForm attempt.state
                            |> Tuple.first
                            |> Form.problems Locale.en employeeForm
                            |> List.map .field
                            |> Expect.equal (List.take 1 (List.drop 1 phoneIds))

                    Nothing ->
                        Expect.fail "Expected one validated request"
        , test "atLeast and withMessage after it keep their own work" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Form.init employeeForm
                            |> Form.rowFields e.contacts
                            |> List.length
                            |> Expect.equal 1
                    , \_ ->
                        employee
                            |> Form.fillRows e.contacts (\_ _ state -> state) []
                            |> Form.problems Locale.en employeeForm
                            |> List.map .message
                            |> Expect.equal [ "Add a contact" ]
                    ]
                    ()
        , test "each group at each depth reads its own flag" <|
            \_ ->
                let
                    parts =
                        Form.rowFields o.parts nested

                    pieceIds part =
                        Form.rowFields part.pieces nested |> List.map (\row -> Form.domId row.amount)

                    noteIds part =
                        Form.rowFields part.notes nested |> List.map (\row -> Form.domId row.amount)

                    expected =
                        -- in the order of the form: the first part's notes, then the second part's pieces
                        (List.take 1 parts |> List.concatMap noteIds |> List.drop 1)
                            ++ (List.drop 1 parts |> List.concatMap pieceIds |> List.take 1)
                in
                Expect.all
                    [ \_ -> List.length expected |> Expect.equal 2
                    , \_ ->
                        Form.rejected
                            (List.map (\key -> { field = key, label = "", message = "Wrong", step = Nothing })
                                [ "parts.2.pieces.1.amount", "parts.1.notes.1.amount" ]
                            )
                            outerForm
                            nested
                            |> Tuple.first
                            |> Form.problems Locale.en outerForm
                            |> List.map .field
                            |> Expect.equal expected
                    ]
                    ()
        ]


type alias BackupFields =
    { backupPhone : Form.Field String
    , contacts : Form.Field (Form.Rows ContactFields)
    }


type alias Backup =
    { backupPhone : Maybe String
    , contacts : List Contact
    }


{-| A field whose server key looks like a path into the contacts.
-}
backupForm : Form.Form () BackupFields Backup
backupForm =
    Spec.define "backup" BackupFields Backup
        |> Spec.with (Spec.text "Backup phone" |> Spec.serverKey "contacts.1.phone")
        |> Spec.with (Spec.rows { label = "Contacts", item = \_ -> "Contact" } contactForm |> Spec.serverRowsFromOne)
        |> Spec.build


b : BackupFields
b =
    Form.fields backupForm


backup : Form.State ()
backup =
    Form.init backupForm
        |> Form.set b.backupPhone "99999999"
        |> Form.fillRows b.contacts (\phone row -> Form.set row.phone phone) [ "11111111", "22222222" ]


type alias PieceFields =
    { amount : Form.Field (Maybe Float) }


type alias Piece =
    { amount : Maybe Float }


pieceForm : Form.Form () PieceFields Piece
pieceForm =
    Spec.define "piece" PieceFields Piece
        |> Spec.with (Spec.number "Amount")
        |> Spec.build


type alias PartFields =
    { pieces : Form.Field (Form.Rows PieceFields)
    , notes : Form.Field (Form.Rows PieceFields)
    }


type alias Part =
    { pieces : List Piece
    , notes : List Piece
    }


partForm : Form.Form () PartFields Part
partForm =
    Spec.define "part" PartFields Part
        |> Spec.with (Spec.rows { label = "Pieces", item = \_ -> "Piece" } pieceForm |> Spec.serverRowsFromOne)
        |> Spec.with (Spec.rows { label = "Notes", item = \_ -> "Note" } pieceForm)
        |> Spec.build


type alias OuterFields =
    { parts : Form.Field (Form.Rows PartFields) }


type alias Outer =
    { parts : List Part }


{-| Parts and their pieces are numbered from 1 by the server, the notes of a
part from 0.
-}
outerForm : Form.Form () OuterFields Outer
outerForm =
    Spec.define "outer" OuterFields Outer
        |> Spec.with (Spec.rows { label = "Parts", item = \_ -> "Part" } partForm |> Spec.serverRowsFromOne)
        |> Spec.build


o : OuterFields
o =
    Form.fields outerForm


{-| Two parts, each with two pieces and two notes.
-}
nested : Form.State ()
nested =
    Form.init outerForm
        |> Form.fillRows o.parts
            (\_ part ->
                Form.fillRows part.pieces (\amount row -> Form.set row.amount (Just amount)) [ 1, 2 ]
                    >> Form.fillRows part.notes (\amount row -> Form.set row.amount (Just amount)) [ 3, 4 ]
            )
            [ (), () ]



-- AN IDENTIFIER LOADED FROM THE SERVER


type alias PayeeFields =
    { name : Form.Field String
    , bankAccount : Form.Field (Maybe String)
    }


type alias Payee =
    { name : String
    , bankAccount : Maybe String
    }


payeeForm : Form.Form () PayeeFields Payee
payeeForm =
    Spec.define "payee" PayeeFields Payee
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.norwegianBankAccount "Bank account")
        |> Spec.build


p : PayeeFields
p =
    Form.fields payeeForm


{-| A record written before the check digit was checked: 1234.56.78900 has a
wrong check digit (1234.56.78903 is right).
-}
legacy : Form.State ()
legacy =
    Form.init payeeForm
        |> Form.set p.name "Acme"
        |> Form.set p.bankAccount (Just "12345678900")
        |> Form.markClean


{-| A record whose account was cut short: seven of eleven digits.
-}
short : Form.State ()
short =
    Form.init payeeForm
        |> Form.set p.name "Acme"
        |> Form.set p.bankAccount (Just "1234567")
        |> Form.markClean


accountView : Form.State () -> Html Form.Msg
accountView state =
    Form.maskedInput (Form.bind Locale.en identity payeeForm state) p.bankAccount []


loadedIdentifier : Test
loadedIdentifier =
    describe "a masked value loaded from the server"
        [ test "a value that fails the mask is a problem of the form" <|
            \_ ->
                Form.problems Locale.en payeeForm legacy
                    |> List.map .label
                    |> Expect.equal [ "Bank account" ]
        , test "it blocks the save: submit sends nothing" <|
            \_ ->
                (Form.submit Locale.en payeeForm legacy).request
                    |> Maybe.map .values
                    |> Expect.equal Nothing
        , test "the field shows the server's text, written in its groups, not emptied" <|
            \_ ->
                accountView legacy
                    |> Query.fromHtml
                    |> Query.find [ Selector.tag "input" ]
                    |> Query.has [ Selector.attribute (Attr.value "1234.56.78900") ]
        , test "a wrong check digit, which more typing cannot fix, shows at once" <|
            \_ ->
                accountView legacy
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-field--invalid" ]
                        , Query.has [ Selector.text "The check digit is wrong" ]
                        ]
        , test "a value that is too short is quiet until Save, then shown at the field" <|
            \_ ->
                Expect.all
                    [ \_ -> accountView short |> Query.fromHtml |> Query.hasNot [ Selector.class "klar-field--invalid" ]
                    , \_ -> Form.problems Locale.en payeeForm short |> List.map .label |> Expect.equal [ "Bank account" ]
                    , \_ ->
                        accountView (Form.submit Locale.en payeeForm short).state
                            |> Query.fromHtml
                            |> Query.has [ Selector.class "klar-field--invalid" ]
                    ]
                    ()
        , test "reveal after loading shows a too short value at once and leaves the form clean" <|
            \_ ->
                let
                    revealed =
                        Form.reveal payeeForm short |> Tuple.first
                in
                Expect.all
                    [ \_ -> accountView revealed |> Query.fromHtml |> Query.has [ Selector.class "klar-field--invalid" ]
                    , \_ -> Form.isDirty revealed |> Expect.equal False
                    ]
                    ()
        , test "the corrected identifier is saved" <|
            \_ ->
                legacy
                    |> Form.set p.bankAccount (Just "12345678903")
                    |> Form.toValues Locale.en payeeForm
                    |> Result.map .bankAccount
                    |> Expect.equal (Ok (Just "12345678903"))
        , test "an optional field the user empties is saved empty" <|
            \_ ->
                legacy
                    |> Form.set p.bankAccount Nothing
                    |> Form.toValues Locale.en payeeForm
                    |> Result.map .bankAccount
                    |> Expect.equal (Ok Nothing)
        , test "revert after loading puts the server's text back and leaves the form clean" <|
            \_ ->
                let
                    reverted =
                        Form.revert payeeForm legacy
                in
                Expect.all
                    [ \_ ->
                        accountView reverted
                            |> Query.fromHtml
                            |> Query.find [ Selector.tag "input" ]
                            |> Query.has [ Selector.attribute (Attr.value "1234.56.78900") ]
                    , \_ -> Form.isDirty reverted |> Expect.equal False
                    ]
                    ()
        , test "emptying the field and reverting does not save Nothing over the server's value" <|
            \_ ->
                legacy
                    |> Form.set p.bankAccount Nothing
                    |> Form.revert payeeForm
                    |> Form.toValues Locale.en payeeForm
                    |> Result.map .bankAccount
                    |> Expect.err
        , test "an edit from one invalid identifier to another is dirty" <|
            \_ ->
                Expect.all
                    [ \_ -> Form.isDirty legacy |> Expect.equal False
                    , \_ -> legacy |> Form.set p.bankAccount (Just "1234567890") |> Form.isDirty |> Expect.equal True
                    , \_ -> legacy |> Form.set p.bankAccount (Just "1234567890") |> Form.revert payeeForm |> Form.isDirty |> Expect.equal False
                    ]
                    ()
        , test "a value that is too short is quiet until the user leaves the field" <|
            \_ ->
                accountView (blurAccount short)
                    |> Query.fromHtml
                    |> Expect.all
                        [ Query.has [ Selector.class "klar-field--invalid" ]
                        , Query.has [ Selector.text "Too short: 7 of 11 digits" ]
                        ]
        , test "too many characters, loaded, show at once" <|
            \_ ->
                accountView (loaded "123456789012")
                    |> Query.fromHtml
                    |> Query.has [ Selector.class "klar-field--invalid" ]
        , test "a character that does not belong, loaded, shows at once and is kept" <|
            \_ ->
                let
                    view =
                        accountView (loaded "1234X678903")
                in
                Expect.all
                    [ \_ -> view |> Query.fromHtml |> Query.has [ Selector.class "klar-field--invalid" ]
                    , \_ -> view |> Query.fromHtml |> Query.find [ Selector.tag "input" ] |> Query.has [ Selector.attribute (Attr.value "1234X678903") ]
                    ]
                    ()
        , test "after Save the summary holds the specific message of a too short value" <|
            \_ ->
                Form.summary (Form.bind Locale.en identity payeeForm (Form.submit Locale.en payeeForm short).state)
                    |> Query.fromHtml
                    |> Query.has [ Selector.text "Too short" ]
        ]


{-| A record loaded with this bank account.
-}
loaded : String -> Form.State ()
loaded account =
    Form.init payeeForm
        |> Form.set p.name "Acme"
        |> Form.set p.bankAccount (Just account)
        |> Form.markClean


{-| Leaves the bank account field as the user does, through the control's own message.
-}
blurAccount : Form.State () -> Form.State ()
blurAccount state =
    case
        accountView state
            |> Query.fromHtml
            |> Query.find [ Selector.tag "input" ]
            |> Event.simulate Event.blur
            |> Event.toResult
    of
        Ok msg ->
            Form.update payeeForm msg state |> Tuple.first

        Err _ ->
            state



-- A NORWEGIAN ACCOUNT NUMBER OR AN IBAN


type AccountKind
    = Domestic
    | Abroad


accountKindIds : Ids AccountKind
accountKindIds =
    Ids.list
        (\kind ->
            case kind of
                Domestic ->
                    "domestic"

                Abroad ->
                    "abroad"
        )
        [ Domestic, Abroad ]


type alias AccountFields =
    { accountKind : Form.Field (Maybe AccountKind)
    , bankAccount : Form.Field (Maybe String)
    , iban : Form.Field (Maybe String)
    }


type alias Account =
    { accountKind : AccountKind
    , bankAccount : Maybe String
    , iban : Maybe String
    }


isKind : AccountKind -> AccountFields -> Form.State () -> Bool
isKind kind handles state =
    Form.get handles.accountKind state == Just kind


accountForm : Form.Form () AccountFields Account
accountForm =
    Spec.define "payout" AccountFields Account
        |> Spec.with (Spec.choice accountKindIds "Account in" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.norwegianBankAccount "Account number")
        |> Spec.with (Spec.masked MaskedInput.iban "IBAN")
        |> Spec.shownWhen (isKind Domestic) .bankAccount
        |> Spec.requiredWhen (isKind Domestic) .bankAccount
        |> Spec.shownWhen (isKind Abroad) .iban
        |> Spec.requiredWhen (isKind Abroad) .iban
        |> Spec.build


a : AccountFields
a =
    Form.fields accountForm


{-| The one account the server stores, from the field that is shown.
-}
accountOf : Account -> Maybe String
accountOf values =
    case values.accountKind of
        Domestic ->
            values.bankAccount

        Abroad ->
            values.iban


ibanView : Form.State () -> Html Form.Msg
ibanView state =
    Form.maskedInput (Form.bind Locale.en identity accountForm state) a.iban []


both : AccountKind -> Form.State ()
both kind =
    Form.init accountForm
        |> Form.set a.bankAccount (Just "86011117947")
        |> Form.set a.iban (Just "NO9386011117947")
        |> Form.set a.accountKind (Just kind)


accountOrIban : Test
accountOrIban =
    describe "an account number or an IBAN (two fields, one shown)"
        [ test "a domestic account gives the account number, and the IBAN is not drawn" <|
            \_ ->
                Expect.all
                    [ \_ ->
                        Form.toValues Locale.en accountForm (both Domestic)
                            |> Result.map (\values -> ( accountOf values, values.iban ))
                            |> Expect.equal (Ok ( Just "86011117947", Nothing ))
                    , \_ -> ibanView (both Domestic) |> Query.fromHtml |> Query.hasNot [ Selector.tag "input" ]
                    ]
                    ()
        , test "an account abroad gives the IBAN" <|
            \_ ->
                Form.toValues Locale.en accountForm (both Abroad)
                    |> Result.map (\values -> ( accountOf values, values.bankAccount ))
                    |> Expect.equal (Ok ( Just "NO9386011117947", Nothing ))
        , test "the shown field is required, the hidden one is not" <|
            \_ ->
                Form.init accountForm
                    |> Form.set a.accountKind (Just Abroad)
                    |> Form.problems Locale.en accountForm
                    |> List.map .label
                    |> Expect.equal [ "IBAN" ]
        , test "switching the kind back keeps what was written in the other field" <|
            \_ ->
                both Domestic
                    |> Form.set a.accountKind (Just Abroad)
                    |> Form.set a.accountKind (Just Domestic)
                    |> Form.get a.iban
                    |> Expect.equal (Just "NO9386011117947")
        ]
