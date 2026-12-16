module Page.BankMapping exposing (Fields, init, sync, update, view)

{-| The settings of step 2 of the statement import: the character set, the separator, the
header row, the date format, the decimal mark and the column of each field, as `Select`s that
show what the server guessed and let the person correct it. A change of the character set,
separator or header row makes the server read the columns again (`guess`); any other change
keeps the rest as it is.
-}

import Api.Bank exposing (Mapping)
import Copy.Bank as T
import Dict exposing (Dict)
import Html exposing (Html)
import Klar.Layout as Layout
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)


type alias Fields =
    Dict String (Select.State String)


keys : List String
keys =
    [ "encoding", "separator", "headerRow", "dateFormat", "decimal", "date", "text", "amount", "in", "out", "reference", "kid", "counterparty" ]


init : Fields
init =
    keys |> List.map (\key -> ( key, Select.init ("bank-map-" ++ key) )) |> Dict.fromList


noneId : String
noneId =
    "-none-"


idOf : String -> Mapping -> String
idOf key m =
    let
        column name =
            if String.isEmpty name then
                noneId

            else
                name
    in
    case key of
        "encoding" ->
            m.encoding

        "separator" ->
            if m.separator == "\t" then
                "tab"

            else
                m.separator

        "headerRow" ->
            String.fromInt m.headerRow

        "dateFormat" ->
            m.dateFormat

        "decimal" ->
            m.decimal

        "date" ->
            column m.date

        "text" ->
            column m.text

        "amount" ->
            column m.amount

        "in" ->
            column m.inColumn

        "out" ->
            column m.outColumn

        "reference" ->
            column m.reference

        "kid" ->
            column m.kid

        _ ->
            column m.counterparty


{-| Show the mapping the server answered with.
-}
sync : Mapping -> Fields -> Fields
sync mapping fields =
    Dict.map (\key state -> Select.setValue (Just (idOf key mapping)) state) fields


{-| One `Select` moved. When its value changed, the new mapping and whether the server is to
read the columns again.
-}
update : String -> Select.Msg String -> Mapping -> Fields -> ( Fields, Cmd (Select.Msg String), Maybe ( Mapping, Bool ) )
update key msg mapping fields =
    case Dict.get key fields of
        Nothing ->
            ( fields, Cmd.none, Nothing )

        Just state ->
            let
                ( next, cmd ) =
                    Select.update msg state

                changed =
                    case Select.value next of
                        Just id ->
                            if id /= idOf key mapping then
                                Just (apply key id mapping)

                            else
                                Nothing

                        Nothing ->
                            Nothing
            in
            ( Dict.insert key next fields, cmd, changed )


apply : String -> String -> Mapping -> ( Mapping, Bool )
apply key id m =
    let
        column =
            if id == noneId then
                ""

            else
                id
    in
    case key of
        "encoding" ->
            ( { m | encoding = id }, True )

        "separator" ->
            ( { m
                | separator =
                    if id == "tab" then
                        "\t"

                    else
                        id
              }
            , True
            )

        "headerRow" ->
            ( { m | headerRow = String.toInt id |> Maybe.withDefault 0 }, True )

        "dateFormat" ->
            ( { m | dateFormat = id }, False )

        "decimal" ->
            ( { m | decimal = id }, False )

        "date" ->
            ( { m | date = column }, False )

        "text" ->
            ( { m | text = column }, False )

        "amount" ->
            ( { m | amount = column }, False )

        "in" ->
            ( { m | inColumn = column }, False )

        "out" ->
            ( { m | outColumn = column }, False )

        "reference" ->
            ( { m | reference = column }, False )

        "kid" ->
            ( { m | kid = column }, False )

        _ ->
            ( { m | counterparty = column }, False )


view : Settings -> Bool -> (String -> Select.Msg String -> msg) -> Mapping -> Fields -> Html msg
view settings busy toMsg mapping fields =
    let
        locale =
            Settings.locale settings

        field key label options =
            case Dict.get key fields of
                Just state ->
                    Select.view (toMsg key)
                        [ Select.label label
                        , Select.options options
                        , Select.disabled busy
                        , Select.settings settings
                        ]
                        state

                Nothing ->
                    Html.text ""

        columnOptions =
            Select.option noneId (T.none locale)
                :: List.map (\h -> Select.option h h) (List.filter (\h -> not (String.isEmpty h)) mapping.headers)

        headerRows =
            List.range 0 (max 4 mapping.headerRow)
                |> List.map (\i -> Select.option (String.fromInt i) (T.headerRowName locale i))
    in
    Layout.grid [ Layout.columns 3, Layout.gap 3 ]
        [ field "encoding" (T.encodingLabel locale) (List.map (\e -> Select.option e (T.encodingName e)) [ "utf8", "cp1252" ])
        , field "separator" (T.separatorLabel locale) (List.map (\s -> Select.option s (T.separatorName locale s)) [ ";", ",", "tab" ])
        , field "headerRow" (T.headerRowLabel locale) headerRows
        , field "dateFormat" (T.dateFormatLabel locale) (List.map (\f -> Select.option f (T.dateFormatName f)) [ "dmy", "iso" ])
        , field "decimal" (T.decimalLabel locale) (List.map (\d -> Select.option d (T.decimalName locale d)) [ "comma", "dot" ])
        , field "date" (T.dateColumn locale) columnOptions
        , field "text" (T.textColumn locale) columnOptions
        , field "amount" (T.amountColumn locale) columnOptions
        , field "in" (T.inColumn locale) columnOptions
        , field "out" (T.outColumn locale) columnOptions
        , field "reference" (T.referenceColumn locale) columnOptions
        , field "kid" (T.kidColumn locale) columnOptions
        , field "counterparty" (T.counterpartyColumn locale) columnOptions
        ]
