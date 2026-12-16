module Klar.Internal.Css.Flow exposing (css)

{-| The rules of `flow`, part of the stylesheet of the package. Edit the CSS here;
`Klar.Internal.Css` puts the parts together in order.
-}


css : String
css =
    -- ==========================================================================
    -- Pages and flow
    -- status page, bulk action bar, leave guard, undo history
    -- ==========================================================================
    --
    -- ---- Status page --------------------------------------------------------
    -- A result that is the whole page. It fills the box it is in without making it
    -- scroll (min-height, never height), and grows when its content needs more room;
    -- on its own, without a shell, it is as tall as the window.
    -- -------------------------------------------------------------------------
    """
.klar-status-page {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: var(--klar-space-2);
  min-height: 100%;
  min-width: 0;
  padding: var(--klar-space-8) var(--klar-space-6);
  text-align: center;
  color: var(--klar-text-secondary);
}
.klar-status-page--standalone {
  min-height: 100vh;
  min-height: 100dvh;
  background: var(--klar-bg);
}"""
        -- The content of the app shell is a box of known height; its page wrapper has to
        -- pass that height on for a status page to fill it.
        ++ """
.klar-app-shell__page:has(> .klar-status-page) { height: 100%; }
.klar-status-page__icon {
  display: flex;
  align-items: center;
  justify-content: center;
  flex: none;
  width: 64px;
  height: 64px;
  margin-bottom: var(--klar-space-3);
  border-radius: 50%;
  background: var(--klar-gray-100);
  color: var(--klar-gray-600);
}
.klar-status-page__icon .klar-icon { --klar-icon-size: 32px; }
.klar-status-page--success .klar-status-page__icon { background: var(--klar-success-subtle); color: var(--klar-success); }
.klar-status-page--warning .klar-status-page__icon { background: var(--klar-warning-subtle); color: var(--klar-warning); }
.klar-status-page--danger .klar-status-page__icon { background: var(--klar-danger-subtle); color: var(--klar-danger); }"""
        -- Titles, explanations and references come from the backend: a long word or an
        -- address breaks instead of pushing the page wider than its box.
        ++ """
.klar-status-page__title {
  max-width: 32ch;
  font-size: var(--klar-text-2xl);
  font-weight: var(--klar-weight-bold);
  line-height: var(--klar-leading-tight);
  color: var(--klar-text);
  overflow-wrap: anywhere;
}
.klar-status-page__title:focus-visible { outline-offset: 4px; border-radius: var(--klar-radius); }
.klar-status-page__description {
  max-width: 52ch;
  font-size: var(--klar-text-lg);
  overflow-wrap: anywhere;
}
.klar-status-page__actions {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: var(--klar-space-2);
  margin-top: var(--klar-space-4);
}
.klar-status-page__meta {
  display: flex;
  flex-wrap: wrap;
  justify-content: center;
  gap: 2px var(--klar-space-4);
  margin-top: var(--klar-space-6);
  max-width: 100%;
  font-size: var(--klar-text-xs);
  color: var(--klar-text-muted);
}
.klar-status-page__detail { min-width: 0; overflow-wrap: anywhere; }
.klar-status-page__detail-name { font-weight: var(--klar-weight-medium); }"""
        -- One click selects the whole value: copying to the clipboard needs JavaScript.
        ++ """
.klar-status-page__value {
  font-family: var(--klar-font-mono);
  color: var(--klar-text-secondary);
  -webkit-user-select: all;
  user-select: all;
}"""
        -- ---- Bulk bar -------------------------------------------------------------
        -- The toolbar and the bar share one grid cell: the cell is as big as the bigger
        -- of the two, so showing the bar moves nothing. The covered toolbar keeps its
        -- place and its state but cannot be seen or reached; and with nothing selected the
        -- bar is there, invisible (--reserved), to keep its place.
        -- -------------------------------------------------------------------------
        ++ """
.klar-bulk {
  position: relative;
  display: grid;
  grid-template-columns: minmax(0, 1fr);
  min-width: 0;
}"""
        -- Focused with Klar.focus and the id of the box after the bar has taken itself away.
        ++ """
.klar-bulk:focus-visible {
  outline: 2px solid var(--klar-focus-color);
  outline-offset: 2px;
  border-radius: var(--klar-radius-lg);
}
.klar-bulk__under,
.klar-bulk__bar {
  grid-area: 1 / 1;
  min-width: 0;
}
.klar-bulk__under--covered { visibility: hidden; }"""
        -- Read by screen readers only; takes no room and no clicks.
        ++ """
.klar-bulk__live { pointer-events: none; }
.klar-bulk__bar {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  align-content: center;
  gap: var(--klar-space-1h) var(--klar-space-3);
  padding: var(--klar-space-1h) var(--klar-space-2);
  background: var(--klar-primary-subtle);
  border: 1px solid var(--klar-primary-border);
  border-radius: var(--klar-radius-lg);
  color: var(--klar-blue-800);
}
.klar-bulk__bar:not(.klar-bulk__bar--reserved) { animation: klar-fade-in var(--klar-dur) var(--klar-ease); }"""
        -- With nothing selected the bar is there all the same, as tall as it will be, but out of
        -- sight: it keeps the place for it, so that showing it moves nothing below.
        ++ """
.klar-bulk__bar--reserved {
  visibility: hidden;
  pointer-events: none;
}
.klar-bulk__count {
  flex: none;
  padding: 0 var(--klar-space-1);
  font-weight: var(--klar-weight-bold);
  white-space: nowrap;
}
.klar-bulk__offer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  min-width: 0;
}
.klar-bulk__actions {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-end;
  gap: var(--klar-space-2);
  margin-inline-start: auto;
  max-width: 100%;
}"""
        -- The bar has the size of the toolbar it covers (Toolbar.small, Toolbar.large), so the
        -- shared cell is not taller than a small toolbar and the bar is not smaller than a large one.
        ++ """
.klar-bulk:has(> .klar-bulk__under > .klar-toolbar--sm) > .klar-bulk__bar {
  --klar-control: var(--klar-control-sm);
  padding: var(--klar-space-1) var(--klar-space-1h);
  gap: var(--klar-space-1) var(--klar-space-1h);
}
.klar-bulk:has(> .klar-bulk__under > .klar-toolbar--lg) > .klar-bulk__bar {
  --klar-control: var(--klar-control-lg);
  padding: var(--klar-space-2) var(--klar-space-3);
}
@media (forced-colors: active) {"""
        -- the tint that tells the bar from the toolbar is gone: the border says it
        ++ """
  .klar-bulk__bar { border-color: Highlight; }
}"""
        -- ---- Leave guard ----------------------------------------------------------
        -- The question is a small modal; this is the sentence in it.
        -- -------------------------------------------------------------------------
        ++ """
.klar-leave__message {
  color: var(--klar-text);
  overflow-wrap: anywhere;
}"""
        -- ---- Undo history controls ----------------------------------------------
        ++ """
.klar-history {
  position: relative;
  display: inline-flex;
  align-items: center;
  gap: var(--klar-space-1);
}"""
        -- The announcement for screen readers: no room, no clicks.
        ++ """
.klar-history__live { pointer-events: none; }
"""
