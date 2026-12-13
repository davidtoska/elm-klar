module Klar.Diff.Texts exposing (Texts, texts)

{-| The built-in text of the diff viewer, in English and Norwegian Bokmål.
-}

import Klar.Format as Format
import Klar.Locale as Locale exposing (Locale)


type alias Texts =
    { defaultLabel : String
    , noChanges : String
    , whitespaceIgnored : String
    , caseIgnored : String
    , lineEndsDiffer : String
    , unified : String
    , split : String
    , layout : String
    , previousChange : String
    , nextChange : String
    , stepThrough : String
    , changeCount : Int -> String
    , changeOf : Int -> Int -> String
    , addedWord : String
    , removedWord : String
    , changedWord : String
    , unchangedWord : String
    , addedCount : Int -> String
    , removedCount : Int -> String
    , changedCount : Int -> String
    , unchangedLines : Int -> String
    , hideUnchanged : Int -> String
    , showMoreUnchanged : Int -> Int -> String
    , changedLinesShown : Int -> Int -> String
    , showMoreChanged : Int -> Int -> String
    , showing : Int -> Int -> String
    , showMore : Int -> String
    , showAll : Int -> String
    , tooLarge : String
    , summaryOld : String
    , summaryNew : String
    , summaryStart : String
    , summaryEnd : String
    , summaryOnlyOld : String
    , summaryOnlyNew : String
    , summaryNote : String
    , lineCount : Int -> String
    , missingNewline : String
    , emptyValue : String
    , shortened : String
    , notJson : String
    , tooDeep : String
    , oldLine : String
    , newLine : String
    , oldChange : String
    , newChange : String
    , oldText : String
    , newText : String
    , changeColumn : String
    , textColumn : String
    , changedFrom : String
    , changedTo : String
    }


texts : Locale -> Texts
texts loc =
    let
        pick nb en =
            Locale.pick loc { nb = nb, en = en }

        number =
            Format.int loc

        count n forms =
            number n ++ " " ++ Format.plural loc n forms
    in
    { defaultLabel = pick "Endringer" "Changes"
    , noChanges = pick "Ingen endringer" "No changes"
    , whitespaceIgnored = pick "Forskjeller i mellomrom ignoreres" "Differences in white space are ignored"
    , caseIgnored = pick "Store og små bokstaver regnes som like" "Upper and lower case count as the same"
    , lineEndsDiffer = pick "Linjeskiftene er ulike (Windows og Unix) og sammenlignes ikke" "The line endings differ (Windows and Unix) and are not compared"
    , unified = pick "Under hverandre" "Unified"
    , split = pick "Side ved side" "Split"
    , layout = pick "Visning" "Layout"
    , previousChange = pick "Forrige endring" "Previous change"
    , nextChange = pick "Neste endring" "Next change"
    , stepThrough = pick "Gå gjennom endringene" "Go through the changes"
    , changeCount = \n -> count n { one = pick "endring" "change", other = pick "endringer" "changes" }
    , changeOf = \i n -> pick ("Endring " ++ number i ++ " av " ++ number n) ("Change " ++ number i ++ " of " ++ number n)
    , addedWord = pick "Lagt til" "Added"
    , removedWord = pick "Fjernet" "Removed"
    , changedWord = pick "Endret" "Changed"
    , unchangedWord = pick "Uendret" "Unchanged"
    , addedCount = \n -> number n ++ " " ++ pick "lagt til" "added"
    , removedCount = \n -> number n ++ " " ++ pick "fjernet" "removed"
    , changedCount = \n -> number n ++ " " ++ pick "endret" "changed"
    , unchangedLines = \n -> count n { one = pick "uendret linje" "unchanged line", other = pick "uendrede linjer" "unchanged lines" }
    , hideUnchanged = \n -> pick "Skjul " "Hide " ++ count n { one = pick "uendret linje" "unchanged line", other = pick "uendrede linjer" "unchanged lines" }
    , showMoreUnchanged = \more left -> pick ("Vis " ++ number more ++ " flere uendrede linjer (" ++ number left ++ " igjen)") ("Show " ++ number more ++ " more unchanged lines (" ++ number left ++ " left)")
    , changedLinesShown = \shown total -> pick ("Viser " ++ number shown ++ " av " ++ number total ++ " endrede linjer") ("Showing " ++ number shown ++ " of " ++ number total ++ " changed lines")
    , showMoreChanged = \more left -> pick ("Vis " ++ number more ++ " flere linjer (" ++ number left ++ " igjen)") ("Show " ++ number more ++ " more lines (" ++ number left ++ " left)")
    , showing = \shown total -> pick ("Viser " ++ number shown ++ " av " ++ number total ++ " endringer") ("Showing " ++ number shown ++ " of " ++ number total ++ " changes")
    , showMore = \n -> pick ("Vis " ++ number n ++ " flere") ("Show " ++ number n ++ " more")
    , showAll = \n -> pick ("Vis alle " ++ number n) ("Show all " ++ number n)
    , tooLarge = pick "For stor til å sammenligne linje for linje: viser et sammendrag" "Too large to compare line by line: showing a summary"
    , summaryOld = pick "Gammel tekst" "Old text"
    , summaryNew = pick "Ny tekst" "New text"
    , summaryStart = pick "Like linjer i begynnelsen" "The same at the start"
    , summaryEnd = pick "Like linjer på slutten" "The same at the end"
    , summaryOnlyOld = pick "Bare i den gamle teksten" "Only in the old text"
    , summaryOnlyNew = pick "Bare i den nye teksten" "Only in the new text"
    , summaryNote = pick "Linjene telles etter innholdet, uansett hvor de står: linjer som bare er flyttet regnes ikke som forskjellige." "Lines are counted by their text, wherever they stand: lines that only moved do not count as different."
    , lineCount = \n -> count n { one = pick "linje" "line", other = pick "linjer" "lines" }
    , missingNewline = pick "Ingen linjeskift på slutten av filen" "No newline at end of file"
    , emptyValue = pick "(tom)" "(empty)"
    , shortened = pick "forkortet" "shortened"
    , notJson = pick "(ikke JSON-data)" "(not JSON data)"
    , tooDeep = pick "(for dypt nøstet til å sammenligne)" "(nested too deeply to compare)"
    , oldLine = pick "Gammel linje" "Old line"
    , newLine = pick "Ny linje" "New line"
    , oldChange = pick "Gammel endring" "Old change"
    , newChange = pick "Ny endring" "New change"
    , oldText = pick "Gammel tekst" "Old text"
    , newText = pick "Ny tekst" "New text"
    , changeColumn = pick "Endring" "Change"
    , textColumn = pick "Tekst" "Text"
    , changedFrom = pick "endret fra" "changed from"
    , changedTo = pick "til" "to"
    }
