module Page.Sso.Draft exposing (Fields, Values, connectionForm, fillValues, load, ofConnection, subject, written)

{-| The connection as the form of single sign-on holds it, and how it is compared with what someone else
saved in the meantime.
-}

import Api.Sso exposing (Connection)
import Conflict
import Copy.Sso as Texts
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Locale exposing (Locale)


type alias Fields =
    { entityId : Form.Field String
    , ssoUrl : Form.Field String
    , certificate : Form.Field String
    }


type alias Values =
    { entityId : String
    , ssoUrl : String
    , certificate : String
    }


connectionForm : Locale -> Form.Form () Fields Values
connectionForm locale =
    Spec.define "sso" Fields Values
        |> Spec.with (Spec.text (Texts.entityId locale) |> Spec.required |> Spec.hint Texts.entityIdHint |> Spec.serverKey "entityId")
        |> Spec.with (Spec.text (Texts.ssoUrl locale) |> Spec.required |> Spec.serverKey "ssoUrl")
        |> Spec.with (Spec.text (Texts.certificate locale) |> Spec.required |> Spec.hint Texts.certificateHint |> Spec.serverKey "certificatePem")
        |> Spec.build


{-| A record written into the form (also for the round-trip test).
-}
fillValues : Locale -> Values -> Form.State () -> Form.State ()
fillValues locale v state =
    let
        f =
            Form.fields (connectionForm locale)
    in
    state
        |> Form.set f.entityId v.entityId
        |> Form.set f.ssoUrl v.ssoUrl
        |> Form.set f.certificate v.certificate


{-| What the form holds, also when it could not be sent.
-}
written : Locale -> Form.State () -> Values
written locale state =
    let
        f =
            Form.fields (connectionForm locale)
    in
    { entityId = Form.get f.entityId state, ssoUrl = Form.get f.ssoUrl state, certificate = Form.get f.certificate state }


ofConnection : Connection -> Values
ofConnection connection =
    { entityId = connection.entityId, ssoUrl = connection.ssoUrl, certificate = connection.certificatePem }


{-| The form with these values, dirty where they are not what the connection has.
-}
load : Locale -> Connection -> Values -> Form.State ()
load locale connection values =
    Form.init (connectionForm locale)
        |> fillValues locale (ofConnection connection)
        |> Form.markClean
        |> fillValues locale values


{-| Compared as the server keeps them, without spaces around.
-}
subject : Locale -> Conflict.Subject Connection Values
subject locale =
    { draftOf = ofConnection
    , parts =
        [ Conflict.part "entityId" (Texts.entityId locale) (.entityId >> String.trim) (\from into -> { into | entityId = from.entityId })
        , Conflict.part "ssoUrl" (Texts.ssoUrl locale) (.ssoUrl >> String.trim) (\from into -> { into | ssoUrl = from.ssoUrl })
        , Conflict.part "certificatePem" (Texts.certificate locale) (.certificate >> String.trim) (\from into -> { into | certificate = from.certificate })
        ]
    }
