module Klar.PermissionMatrix.Codes exposing (..)

{-| The plain codes of `Klar.PermissionMatrix` that do not mention its opaque types
(`Access`, `Cell`, `Msg`): the flags of a row and of a cell, how the parts of the codes
that the lazy rows take are separated and read back, and the arithmetic of the
fingerprint. It is not exposed: `Klar.PermissionMatrix` imports it.
-}


rowIndented : Int
rowIndented =
    1


rowHasCheckbox : Int
rowHasCheckbox =
    2


rowAllGranted : Int
rowAllGranted =
    4


rowSomeGranted : Int
rowSomeGranted =
    8


bitOf : Bool -> Int
bitOf yes =
    if yes then
        1

    else
        0


{-| What separates the parts of `rolesCode` and `cellsCode`. A name that holds it has it
replaced (by U+FFFD, as an HTML parser does), so the parts can be split apart again.
-}
separator : String
separator =
    "\u{0000}"


escapeCode : String -> String
escapeCode text =
    if String.contains separator text then
        String.replace separator (String.fromChar (Char.fromCode 0xFFFD)) text

    else
        text


{-| The first character of a cell in `cellsCode` is its flags plus this.
-}
codeBase : Int
codeBase =
    48


type alias CodedRole =
    { label : String, token : String, reasonId : String }


decodeRoles : String -> List CodedRole
decodeRoles code =
    let
        go parts found =
            case parts of
                label :: token :: reasonId :: rest ->
                    go rest ({ label = label, token = token, reasonId = reasonId } :: found)

                _ ->
                    List.reverse found
    in
    go (String.split separator code) []


flagGranted : Int
flagGranted =
    1


flagInheriting : Int
flagInheriting =
    2


flagOverriding : Int
flagOverriding =
    4


flagInheritedGranted : Int
flagInheritedGranted =
    8


flagLocked : Int
flagLocked =
    16


flagChanged : Int
flagChanged =
    32


flagEditable : Int
flagEditable =
    64


flagStop : Int
flagStop =
    128


hasFlag : Int -> Int -> Bool
hasFlag flag flags =
    modBy (flag * 2) flags >= flag


hashPrime : Int
hashPrime =
    1000000007


{-| The weight of a place in the fingerprint: never 0, and small enough that three times it
plus a fingerprint is exact. It is not linear in the place (a square term), so two changes
of different size at different places do not cancel out, as they would with weights c, 2c, 3c.
-}
hashWeight : Int -> Int -> Int
hashWeight permissionIndex roleIndex =
    let
        place =
            permissionIndex * 7919 + roleIndex + 1

        weight =
            modBy hashPrime (modBy hashPrime (place * place) * 48271 + place)
    in
    if weight == 0 then
        1

    else
        weight
