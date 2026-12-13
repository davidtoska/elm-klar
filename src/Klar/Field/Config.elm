module Klar.Field.Config exposing
    ( Config
    , empty
    , error
    , hint
    , id
    , isLabelHidden
    , isRequired
    , label
    , optionalText
    , setError
    , setHint
    , setId
    , setLabel
    , setLabelHidden
    , setOptionalText
    , setRequired
    , withoutHint
    )

{-| The description of a field, shared by `Klar.Field` and the controls that
keep one. Not exposed by the package: `Klar.Field` re-exports the type, `empty`
and the setters with their documentation. The type is opaque, so a field that
gains a property later is not a breaking change; controls read it with the
accessors below.
-}


type Config
    = Config Data


type alias Data =
    { id : String
    , label : Maybe String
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
    update (\data -> { data | label = Just value })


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
