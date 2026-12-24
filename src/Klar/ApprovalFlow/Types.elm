module Klar.ApprovalFlow.Types exposing (..)

{-| The private configuration and render environment of `Klar.ApprovalFlow`. Not exposed.
The public types stay in `Klar.ApprovalFlow` so that they remain opaque and documented there.
-}

import Klar.ApprovalFlow.Text exposing (Texts)
import Klar.Avatar as Avatar
import Klar.Date exposing (Date)
import Klar.Locale as Locale exposing (Locale)
import Klar.Settings as Settings exposing (Settings)
import Time


{-| When a step is due: at a moment (`withDue`) or on a day (`withDueDate`).
-}
type Due
    = DueAt Time.Posix
    | DueOn Date


type alias Config approver msg =
    { locale : Locale
    , settings : Settings
    , horizontal : Bool
    , label : Maybe String
    , viewer : Maybe approver
    , onApprove : Maybe msg
    , onReject : Maybe msg
    , onReturn : Maybe msg
    , deciding : Bool
    , headingLevel : Int
    , onRetry : Maybe msg
    , id : Maybe String
    }


defaultConfig : Config approver msg
defaultConfig =
    { locale = Locale.default
    , settings = Settings.default
    , horizontal = False
    , label = Nothing
    , viewer = Nothing
    , onApprove = Nothing
    , onReject = Nothing
    , onReturn = Nothing
    , deciding = False
    , headingLevel = 3
    , onRetry = Nothing
    , id = Nothing
    }


type alias Env approver msg =
    { config : Config approver msg
    , t : Texts
    , person : approver -> Avatar.Entry
    , current : Maybe Int
    , total : Int
    , canDecide : Bool

    -- the decide buttons are busy: a decision of the viewer is on its way
    , busy : Bool
    }
