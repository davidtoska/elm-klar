module Page.Security.Policy exposing (Draft, Policy, decoder, firstToSave, keepOthers, subject)

{-| The security policy of an organisation, the draft its four cards hold, and how the draft and a newer
policy are put together: a card is saved alone, and someone else may have saved another one.
-}

import Conflict
import Copy.Security as Texts
import Json.Decode as Decode exposing (Decoder)
import Klar.Locale exposing (Locale)


type alias Policy =
    { minLength : Int
    , requireMfa : Bool
    , graceDays : Int
    , sessionHours : Int
    , idleMinutes : Int
    , ips : List String
    , version : Int
    }


decoder : Decoder Policy
decoder =
    Decode.map7 Policy
        (Decode.field "minPasswordLength" Decode.int)
        (Decode.field "requireMfa" Decode.bool)
        (Decode.field "mfaGraceDays" Decode.int)
        (Decode.field "sessionHours" Decode.int)
        (Decode.field "idleMinutes" Decode.int)
        (Decode.field "allowedIps" (Decode.list Decode.string))
        (Decode.field "version" Decode.int)


{-| What the four cards hold, as it is typed.
-}
type alias Draft =
    { minLength : String
    , requireMfa : Bool
    , graceDays : String
    , sessionHours : String
    , idleMinutes : String
    , ips : List String
    }


subject : Locale -> Conflict.Subject Policy Draft
subject locale =
    { draftOf =
        \policy ->
            Draft (String.fromInt policy.minLength) policy.requireMfa (String.fromInt policy.graceDays) (String.fromInt policy.sessionHours) (String.fromInt policy.idleMinutes) policy.ips
    , parts =
        [ Conflict.part "password" (Texts.minLength locale) .minLength (\from into -> { into | minLength = from.minLength })
        , Conflict.part "mfa" (Texts.requireMfa locale) (.requireMfa >> Texts.onOff locale) (\from into -> { into | requireMfa = from.requireMfa })
        , Conflict.part "mfa-grace" (Texts.gracedays locale) .graceDays (\from into -> { into | graceDays = from.graceDays })
        , Conflict.part "sessions" (Texts.sessionHours locale) .sessionHours (\from into -> { into | sessionHours = from.sessionHours })
        , Conflict.part "sessions-idle" (Texts.idleMinutes locale) .idleMinutes (\from into -> { into | idleMinutes = from.idleMinutes })
        , Conflict.part "ips" (Texts.allowedIps locale) (.ips >> String.join ", ") (\from into -> { into | ips = from.ips })
        ]
    }


{-| The first card whose choices are not what the server holds.
-}
firstToSave : Locale -> Policy -> Draft -> String
firstToSave locale policy draft =
    let
        about =
            subject locale
    in
    List.filter (\p -> p.text draft /= p.text (about.draftOf policy)) about.parts
        |> List.head
        |> Maybe.andThen (.key >> String.split "-" >> List.head)
        |> Maybe.withDefault "password"


{-| The draft after a save of one card. What is written on the other cards is not saved yet, and stays.
-}
keepOthers : Locale -> String -> Policy -> Policy -> Draft -> Draft
keepOthers locale section before saved yours =
    let
        about =
            subject locale

        keep p draft =
            if String.startsWith section p.key || p.text yours == p.text (about.draftOf before) then
                draft

            else
                p.copy yours draft
    in
    List.foldl keep (about.draftOf saved) about.parts
