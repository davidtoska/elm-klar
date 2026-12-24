module Forms exposing (ArticleFields, ArticleValues, CommentFields, CommentValues, ProfileFields, ProfileValues, RegistrationFields, RegistrationValues, article, articleFields, articleState, comment, commentFields, encodeArticle, encodeProfile, profile, profileFields, profileState, registration, registrationFields)

import Api
import Json.Encode as E
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Validate as Validate


type alias ArticleFields =
    { title : Form.Field String, description : Form.Field String, body : Form.Field String, tags : Form.Field (List String) }


type alias ArticleValues =
    { title : String, description : String, body : String, tags : List String }


article : Form.Form () ArticleFields ArticleValues
article =
    Spec.define "article-editor" ArticleFields ArticleValues
        |> Spec.with (Spec.text "Title" |> Spec.required |> Spec.rules [ Validate.maxLength 200 ])
        |> Spec.with (Spec.text "Description" |> Spec.required |> Spec.rules [ Validate.maxLength 500 ] |> Spec.hint (\_ -> "A short introduction for the article feed."))
        |> Spec.with (Spec.text "Article body" |> Spec.required |> Spec.serverKey "body" |> Spec.rules [ Validate.maxLength 100000 ])
        |> Spec.with (Spec.tags "Tags" |> Spec.serverKey "tagList" |> Spec.hint (\_ -> "Press Enter after each tag. Up to 12 tags."))
        |> Spec.build


articleFields : ArticleFields
articleFields =
    Form.fields article


articleState : Api.Article -> Form.State ()
articleState value =
    Form.init article
        |> Form.set articleFields.title value.title
        |> Form.set articleFields.description value.description
        |> Form.set articleFields.body value.body
        |> Form.set articleFields.tags value.tags
        |> Form.markClean


encodeArticle : ArticleValues -> E.Value
encodeArticle value =
    E.object [ ( "article", E.object [ ( "title", E.string value.title ), ( "description", E.string value.description ), ( "body", E.string value.body ), ( "tagList", E.list E.string value.tags ) ] ) ]


type alias ProfileFields =
    { username : Form.Field String, email : Form.Field String, bio : Form.Field String, image : Form.Field String }


type alias ProfileValues =
    { username : String, email : String, bio : Maybe String, image : Maybe String }


profile : Form.Form () ProfileFields ProfileValues
profile =
    Spec.define "profile-editor" ProfileFields ProfileValues
        |> Spec.with (Spec.text "Username" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 32 ])
        |> Spec.with (Spec.text "Demo email" |> Spec.required |> Spec.serverKey "email" |> Spec.rules [ Validate.email ] |> Spec.hint (\_ -> "Use an @example.test address. No email is sent."))
        |> Spec.with (Spec.text "Bio" |> Spec.rules [ Validate.maxLength 2000 ])
        |> Spec.with (Spec.text "Avatar URL" |> Spec.serverKey "image" |> Spec.hint (\_ -> "Optional HTTPS URL. Leave empty to use your initials."))
        |> Spec.build


profileFields : ProfileFields
profileFields =
    Form.fields profile


profileState : Api.User -> Form.State ()
profileState value =
    Form.init profile
        |> Form.set profileFields.username value.username
        |> Form.set profileFields.email value.email
        |> Form.set profileFields.bio value.bio
        |> Form.set profileFields.image value.image
        |> Form.markClean


encodeProfile : ProfileValues -> E.Value
encodeProfile value =
    E.object [ ( "user", E.object [ ( "username", E.string value.username ), ( "email", E.string value.email ), ( "bio", E.string (Maybe.withDefault "" value.bio) ), ( "image", E.string (Maybe.withDefault "" value.image) ) ] ) ]


type alias CommentFields =
    { body : Form.Field String }


type alias CommentValues =
    { body : String }


comment : Form.Form () CommentFields CommentValues
comment =
    Spec.define "comment-composer" CommentFields CommentValues |> Spec.with (Spec.text "Your comment" |> Spec.required |> Spec.serverKey "body" |> Spec.rules [ Validate.maxLength 10000 ]) |> Spec.build


commentFields : CommentFields
commentFields =
    Form.fields comment


type alias RegistrationFields =
    { username : Form.Field String }


type alias RegistrationValues =
    { username : String }


registration : Form.Form () RegistrationFields RegistrationValues
registration =
    Spec.define "demo-registration" RegistrationFields RegistrationValues |> Spec.with (Spec.text "Username" |> Spec.required |> Spec.rules [ Validate.minLength 2, Validate.maxLength 32 ] |> Spec.hint (\_ -> "Letters, digits, dashes and underscores. No password needed.")) |> Spec.build


registrationFields : RegistrationFields
registrationFields =
    Form.fields registration
