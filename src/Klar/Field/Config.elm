module Klar.Field.Config exposing
    ( Config
    , empty
    , error
    , hint
    , id
    , inContext
    , isLabelHidden
    , isRequired
    , label
    , optionalText
    , readLabel
    , setError
    , setHint
    , setId
    , setLabel
    , setLabelHidden
    , setOptionalText
    , setRequired
    , viewLabel
    , viewText
    , withoutHint
    )

{-| The description of a field, shared by `Klar.Field` and the controls that
keep one. Not exposed by the package: `Klar.Field` re-exports the type, `empty`
and the setters with their documentation. The type is opaque, so a field that
gains a property later is not a breaking change; controls read it with the
accessors below.


# A label in a context

A field in a row of a form is named "Line 2, Debit", while people see "Debit" (the row
has its own heading). `Klar.Form` gives every control one label, a `String`, through the
control's public `label`. So the two parts travel in that string: `inContext` joins them
with a character no label has, and `setLabel` (or `readLabel`, in a control that keeps
its label itself) takes them apart. `label` is always the whole name, for `aria-label` and
ids; a control draws its label with `viewLabel`, which hides the context visually.

-}

import Html exposing (Html)
import Html.Attributes as Attr


type Config
    = Config Data


type alias Data =
    { id : String
    , label : Maybe String

    -- the start of `label` that only assistive technology reads ("Line 2, ")
    , context : String
    , hint : Maybe String
    , error : Maybe String
    , required : Bool
    , optionalText : Maybe String
    , labelHidden : Bool
    }


empty : Config
empty =
    Config
        { id = ""
        , label = Nothing
        , context = ""
        , hint = Nothing
        , error = Nothing
        , required = False
        , optionalText = Nothing
        , labelHidden = False
        }


update : (Data -> Data) -> Config -> Config
update change (Config data) =
    Config (change data)


setId : String -> Config -> Config
setId value =
    update (\data -> { data | id = value })


setLabel : String -> Config -> Config
setLabel value =
    let
        read =
            readLabel value
    in
    update (\data -> { data | label = Just read.label, context = read.context })


{-| The label of a field inside something that has a name of its own.

    inContext "Line 2, " "Debit"

-}
inContext : String -> String -> String
inContext context value =
    context ++ mark ++ value


{-| The whole label, and the start of it that is not shown (`""` for most labels).
-}
readLabel : String -> { context : String, label : String }
readLabel value =
    case String.split mark value of
        [ context, own ] ->
            { context = context, label = context ++ own }

        _ ->
            { context = "", label = value }


{-| The invisible separator of Unicode, which stands for nothing else here.
-}
mark : String
mark =
    "\u{2063}"


{-| The text of the label, for the element that shows it.
-}
viewLabel : Config -> List (Html msg)
viewLabel (Config data) =
    viewText { context = data.context, label = Maybe.withDefault "" data.label }


{-| `viewLabel` for a label that was read with `readLabel`.
-}
viewText : { context : String, label : String } -> List (Html msg)
viewText read =
    if read.context == "" then
        [ Html.text read.label ]

    else
        [ Html.span [ Attr.class "klar-sr-only" ] [ Html.text read.context ]
        , Html.text (String.dropLeft (String.length read.context) read.label)
        ]


setLabelHidden : Config -> Config
setLabelHidden =
    update (\data -> { data | labelHidden = True })


setHint : String -> Config -> Config
setHint value =
    update (\data -> { data | hint = Just value })


setError : Maybe String -> Config -> Config
setError value =
    update (\data -> { data | error = value })


setRequired : Bool -> Config -> Config
setRequired value =
    update (\data -> { data | required = value })


setOptionalText : String -> Config -> Config
setOptionalText value =
    update (\data -> { data | optionalText = Just value })


withoutHint : Config -> Config
withoutHint =
    update (\data -> { data | hint = Nothing })


id : Config -> String
id (Config data) =
    data.id


label : Config -> Maybe String
label (Config data) =
    data.label


hint : Config -> Maybe String
hint (Config data) =
    data.hint


error : Config -> Maybe String
error (Config data) =
    data.error


isRequired : Config -> Bool
isRequired (Config data) =
    data.required


optionalText : Config -> Maybe String
optionalText (Config data) =
    data.optionalText


isLabelHidden : Config -> Bool
isLabelHidden (Config data) =
    data.labelHidden
