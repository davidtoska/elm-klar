module Page.BankRuleForm exposing (Fields, Values, accountChoices, encode, fields, fill, form, formOf, question, ruleFields, sample, viewFields)

{-| The form of a bank rule (S28): its declaration, a record in it and out of it, and its fields.
The conditions are a `Klar.RuleBuilder` that offers the fields and operators the server runs.
-}

import Api.Bank
import Api.BankRules exposing (BankRule)
import Copy.BankRules as T
import Dict
import Html exposing (Html)
import Json.Encode as Encode
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale as Locale exposing (Locale)
import Klar.Remote as Remote exposing (Remote)
import Klar.Rule as Rule exposing (Rule)
import Klar.RuleBuilder as RuleBuilder
import Klar.SegmentedControl as SegmentedControl
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Switch as Switch
import Klar.TextInput as TextInput
import Klar.Validate as Validate
import Page.JournalLines as Lines


type alias Fields =
    { name : Form.Field String
    , direction : Form.Field (Maybe String)
    , conditions : Form.Field Rule
    , account : Form.Field (Maybe Int)
    , vatCode : Form.Field (Maybe String)
    , memo : Form.Field String
    , active : Form.Field Bool
    , autoApply : Form.Field Bool
    }


type alias Values =
    { name : String
    , direction : String
    , conditions : Rule
    , account : Int
    , vatCode : Maybe String
    , memo : Maybe String
    , active : Bool
    , autoApply : Bool
    }


form : Form.Form () Fields Values
form =
    Spec.define "bank-rule" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "name" |> Spec.label T.name)
        |> Spec.with (Spec.choice Ids.string "Money" |> Spec.required |> Spec.initial (Just "out") |> Spec.serverKey "direction" |> Spec.label T.direction)
        |> Spec.with (Spec.conditions "The line has" (ruleFields Locale.en []) |> Spec.required |> Spec.withMessage T.conditionsMissing |> Spec.serverKey "rule" |> Spec.label T.conditions)
        |> Spec.with (Spec.choice Ids.int "Post to account" |> Spec.required |> Spec.serverKey "accountId" |> Spec.label T.account)
        |> Spec.with (Spec.choice Ids.string "VAT code" |> Spec.serverKey "vatCode" |> Spec.label T.vatCode)
        |> Spec.with (Spec.text "Text on the entry" |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "memo" |> Spec.label T.memo)
        |> Spec.with (Spec.toggle "Active" |> Spec.initial True |> Spec.label T.active)
        |> Spec.with (Spec.toggle "Post by itself" |> Spec.serverKey "autoApply" |> Spec.label T.autoApply)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| The vocabulary of a rule: the fields of a bank line and the operators the server runs.
-}
ruleFields : Locale -> List Rule.Choice -> List (Rule.Field ())
ruleFields locale accounts =
    let
        words =
            Rule.withOperators [ Rule.Contains, Rule.NotContains, Rule.StartsWith, Rule.Is ]
    in
    [ Rule.bareField "counterparty" (T.counterpartyField locale) Rule.textKind |> words
    , Rule.bareField "text" (T.textField locale) Rule.textKind |> words
    , Rule.bareField "amount" (T.amountField locale) Rule.numberKind |> Rule.withOperators [ Rule.GreaterThan, Rule.LessThan, Rule.Between, Rule.Is ]
    , Rule.bareField "account" (T.accountField locale) (Rule.choiceKind accounts) |> Rule.withOperators [ Rule.Is, Rule.IsAnyOf ]
    ]


sample : Values
sample =
    { name = "Electricity"
    , direction = "in"
    , conditions = Rule.allOf [ Rule.when "counterparty" Rule.Contains [ "Statkraft" ] ]
    , account = 42
    , vatCode = Just "1"
    , memo = Just "{text}"
    , active = False
    , autoApply = True
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.direction (Just v.direction)
        |> Form.set fields.conditions v.conditions
        |> Form.set fields.account (Just v.account)
        |> Form.set fields.vatCode v.vatCode
        |> Form.set fields.memo (Maybe.withDefault "" v.memo)
        |> Form.set fields.active v.active
        |> Form.set fields.autoApply v.autoApply


maybeText : String -> Maybe String
maybeText text =
    if String.isEmpty text then
        Nothing

    else
        Just text


formOf : BankRule -> Form.State ()
formOf r =
    fill
        { name = r.name
        , direction = r.direction
        , conditions = r.rule
        , account = r.accountId
        , vatCode = maybeText r.vatCode
        , memo = maybeText r.memo
        , active = r.active
        , autoApply = r.autoApply
        }
        (Form.init form)
        |> (if r.accountId == 0 then
                Form.set fields.account Nothing

            else
                identity
           )
        |> Form.markClean


settled : Rule -> Encode.Value
settled rule =
    -- the options of a choice are not read by `settled`
    Rule.settled (ruleFields Locale.en []) rule |> Rule.encode


encode : Int -> Values -> Encode.Value
encode version v =
    Encode.object
        [ ( "name", Encode.string v.name )
        , ( "direction", Encode.string v.direction )
        , ( "rule", settled v.conditions )
        , ( "accountId", Encode.int v.account )
        , ( "vatCode", Encode.string (Maybe.withDefault "" v.vatCode) )
        , ( "memo", Encode.string (Maybe.withDefault "" v.memo) )
        , ( "active", Encode.bool v.active )
        , ( "autoApply", Encode.bool v.autoApply )
        , ( "version", Encode.int version )
        ]


accountChoices : Locale -> List Api.Bank.BankAccount -> List Rule.Choice
accountChoices locale accounts =
    List.map (\a -> { value = String.fromInt a.id, label = Locale.pick locale { nb = a.nameNb, en = a.name } }) accounts


{-| What the count of the open lines asks about: the direction and the finished conditions.
`Nothing` while no condition is finished.
-}
question : Form.State () -> Maybe Encode.Value
question state =
    let
        rule =
            Form.get fields.conditions state

        finished =
            Rule.settled (ruleFields Locale.en []) rule
    in
    if finished == Rule.settled [] rule then
        Nothing

    else
        Just
            (Encode.object
                [ ( "direction", Encode.string (Form.get fields.direction state |> Maybe.withDefault "any") )
                , ( "rule", Rule.encode finished )
                ]
            )


viewFields :
    Settings
    -> { accounts : List Rule.Choice, meta : Remote Lines.Meta, count : Remote Int, retry : msg }
    -> Form.View msg
    -> List (Html msg)
viewFields settings config bound =
    let
        locale =
            Settings.locale settings

        accountOptions meta =
            Dict.values meta.byCode
                |> List.filter (\a -> a.postable && a.active)
                |> List.sortBy .code
                |> List.map (\a -> Select.option a.id (a.code ++ " " ++ Lines.accountLabel locale a))

        vatOptions meta =
            meta.vatCodes |> List.filter .active |> List.map (\v -> Select.option v.code v.code)
    in
    [ Form.textInput bound fields.name [ TextInput.settings settings ]
    , Form.segmented bound
        fields.direction
        [ Select.option "out" (T.directionOut locale), Select.option "in" (T.directionIn locale), Select.option "any" (T.directionAny locale) ]
        [ SegmentedControl.settings settings ]
    , Form.ruleBuilder bound
        fields.conditions
        (ruleFields locale config.accounts)
        ([ RuleBuilder.maxDepth 2, RuleBuilder.noNegation, RuleBuilder.hint (T.conditionsHint locale), RuleBuilder.settings settings ]
            ++ (if Remote.isNotAsked config.count then
                    []

                else
                    [ RuleBuilder.matchCount config.count ]
               )
        )
    , FormLayout.grid 2
        [ Form.select bound fields.account (Remote.map accountOptions config.meta) [ Select.onRetry config.retry, Select.settings settings ]
        , Form.select bound fields.vatCode (Remote.map vatOptions config.meta) [ Select.clearable, Select.onRetry config.retry, Select.settings settings ]
        ]
    , Form.textInput bound fields.memo [ TextInput.hint (T.memoHint locale), TextInput.settings settings ]
    , Form.switch bound fields.active [ Switch.settings settings ]
    , Form.switch bound fields.autoApply [ Switch.hint (T.autoApplyHint locale), Switch.settings settings ]
    ]
