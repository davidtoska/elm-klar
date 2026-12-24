module Page.CustomerForm.Declaration exposing
    ( Fields
    , SiteFields
    , SiteValues
    , Values
    , emptyValues
    , encode
    , fields
    , fill
    , fillSite
    , form
    , valuesOf
    )

{-| The customer form as one declaration (plan screen 9): its fields with their labels as
functions of the language, the repeating rows of site addresses (`Spec.rows`, sent as
`addresses`, so a server message for `addresses.2.postalCode` lands on the third row's postal
code), the way a loaded customer is put in, and the JSON the server takes.
-}

import Api.Customers exposing (Detail)
import Copy.Customers as Words
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Locale exposing (Locale)
import Klar.MaskedInput as MaskedInput
import Klar.Validate as Validate


type alias SiteFields =
    { rowId : Form.Field String
    , label : Form.Field String
    , street : Form.Field String
    , postalCode : Form.Field (Maybe String)
    , depot : Form.Field (Maybe Int)
    , accessNote : Form.Field String
    }


type alias SiteValues =
    { rowId : Maybe String
    , label : Maybe String
    , street : String
    , postalCode : String
    , depot : Int
    , accessNote : Maybe String
    }


type alias Fields =
    { name : Form.Field String
    , orgNo : Form.Field (Maybe String)
    , segment : Form.Field (Maybe String)
    , serviceClass : Form.Field (Maybe String)
    , contact : Form.Field String
    , phone : Form.Field String
    , email : Form.Field String
    , invoiceRef : Form.Field String
    , note : Form.Field String
    , addresses : Form.Field (Form.Rows SiteFields)
    }


type alias Values =
    { name : String
    , orgNo : Maybe String
    , segment : String
    , serviceClass : String
    , contact : Maybe String
    , phone : Maybe String
    , email : Maybe String
    , invoiceRef : Maybe String
    , note : Maybe String
    , addresses : List SiteValues
    }


say : String -> Locale -> String
say key locale =
    Words.word locale key


siteForm : Form.Form () SiteFields SiteValues
siteForm =
    Spec.define "address" SiteFields SiteValues
        |> Spec.with (Spec.text "Id" |> Spec.label (say "address") |> Spec.serverKey "id")
        |> Spec.with (Spec.text "Place name" |> Spec.label (say "label") |> Spec.rules [ Validate.maxLength 60 ] |> Spec.serverKey "label")
        |> Spec.with (Spec.text "Street" |> Spec.label (say "street") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "street")
        |> Spec.with (Spec.masked MaskedInput.norwegianPostalCode "Postal code" |> Spec.label (say "postalCode") |> Spec.required |> Spec.serverKey "postalCode")
        |> Spec.with (Spec.choice Ids.int "Depot" |> Spec.label (say "depot") |> Spec.required |> Spec.serverKey "depotId")
        |> Spec.with (Spec.text "Access note" |> Spec.label (say "accessNote") |> Spec.rules [ Validate.maxLength 200 ] |> Spec.serverKey "accessNote")
        |> Spec.build


form : Form.Form () Fields Values
form =
    Spec.define "customer" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.label (say "name") |> Spec.required |> Spec.rules [ Validate.maxLength 120 ] |> Spec.serverKey "name")
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> Spec.label (say "orgNo") |> Spec.serverKey "orgNo")
        |> Spec.with (Spec.choice Ids.string "Segment" |> Spec.label (say "segment") |> Spec.required |> Spec.serverKey "segment")
        |> Spec.with (Spec.choice Ids.string "Service class" |> Spec.label (say "serviceClass") |> Spec.initial (Just "standard") |> Spec.required |> Spec.serverKey "serviceClass")
        |> Spec.with (Spec.text "Contact" |> Spec.label (say "contact") |> Spec.rules [ Validate.maxLength 80 ] |> Spec.serverKey "contact")
        |> Spec.with (Spec.text "Phone" |> Spec.label (say "phone") |> Spec.rules [ Validate.maxLength 30 ] |> Spec.serverKey "phone")
        |> Spec.with (Spec.text "Email" |> Spec.label (say "email") |> Spec.rules [ Validate.email ] |> Spec.serverKey "email")
        |> Spec.with (Spec.text "Invoice reference" |> Spec.label (say "invoiceRef") |> Spec.rules [ Validate.maxLength 40 ] |> Spec.serverKey "invoiceRef")
        |> Spec.with (Spec.text "Note" |> Spec.label (say "note") |> Spec.rules [ Validate.maxLength 500 ] |> Spec.serverKey "note")
        |> Spec.with
            (Spec.rows { label = "addresses", item = \_ -> "Address" } siteForm
                |> Spec.label (say "addressesSection")
                |> Spec.atMost 30
                |> Spec.serverKey "addresses"
            )
        |> Spec.build


fields : Fields
fields =
    Form.fields form


{-| A new customer starts as a standard customer with no addresses.
-}
emptyValues : Values
emptyValues =
    { name = ""
    , orgNo = Nothing
    , segment = ""
    , serviceClass = "standard"
    , contact = Nothing
    , phone = Nothing
    , email = Nothing
    , invoiceRef = Nothing
    , note = Nothing
    , addresses = []
    }


valuesOf : Detail -> Values
valuesOf detail =
    let
        r =
            detail.row

        site s =
            { rowId = Just (String.fromInt s.id)
            , label = Just s.label
            , street = s.street
            , postalCode = s.postalCode
            , depot = s.depotId
            , accessNote = Just s.accessNote
            }
    in
    { name = r.name
    , orgNo =
        if r.orgNo == "" then
            Nothing

        else
            Just r.orgNo
    , segment = r.segment
    , serviceClass = r.serviceClass
    , contact = Just r.contact
    , phone = Just r.phone
    , email = Just r.email
    , invoiceRef = Just r.invoiceRef
    , note = Just r.note
    , addresses = List.map site detail.sites
    }


fill : Values -> Form.State () -> Form.State ()
fill v state =
    state
        |> Form.set fields.name v.name
        |> Form.set fields.orgNo v.orgNo
        |> Form.set fields.segment (Just v.segment)
        |> Form.set fields.serviceClass (Just v.serviceClass)
        |> Form.set fields.contact (Maybe.withDefault "" v.contact)
        |> Form.set fields.phone (Maybe.withDefault "" v.phone)
        |> Form.set fields.email (Maybe.withDefault "" v.email)
        |> Form.set fields.invoiceRef (Maybe.withDefault "" v.invoiceRef)
        |> Form.set fields.note (Maybe.withDefault "" v.note)
        |> Form.fillRows fields.addresses fillSite v.addresses


fillSite : SiteValues -> SiteFields -> Form.State () -> Form.State ()
fillSite s row state =
    state
        |> Form.set row.rowId (Maybe.withDefault "" s.rowId)
        |> Form.set row.label (Maybe.withDefault "" s.label)
        |> Form.set row.street s.street
        |> Form.set row.postalCode (Just s.postalCode)
        |> Form.set row.depot (Just s.depot)
        |> Form.set row.accessNote (Maybe.withDefault "" s.accessNote)


{-| The JSON of a save: the version of an edit, the fields, the address rows (a stored row keeps its id).
-}
encode : Maybe Int -> Values -> E.Value
encode version v =
    let
        text value =
            E.string (Maybe.withDefault "" value)

        site s =
            E.object
                (List.filterMap identity
                    [ s.rowId |> Maybe.andThen String.toInt |> Maybe.map (\id -> ( "id", E.int id ))
                    , Just ( "label", text s.label )
                    , Just ( "street", E.string s.street )
                    , Just ( "postalCode", E.string s.postalCode )
                    , Just ( "depotId", E.int s.depot )
                    , Just ( "accessNote", text s.accessNote )
                    ]
                )
    in
    E.object
        (List.filterMap identity
            [ Maybe.map (\n -> ( "version", E.int n )) version
            , Just ( "name", E.string v.name )
            , Just ( "orgNo", text v.orgNo )
            , Just ( "segment", E.string v.segment )
            , Just ( "serviceClass", E.string v.serviceClass )
            , Just ( "contact", text v.contact )
            , Just ( "phone", text v.phone )
            , Just ( "email", text v.email )
            , Just ( "invoiceRef", text v.invoiceRef )
            , Just ( "note", text v.note )
            , Just ( "addresses", E.list site v.addresses )
            ]
        )
