local _, addon = ...

-- The officers' Note requests page in the new window: every guild note
-- holding a request that was handled (saved, rejected or unreadable) and
-- so needs clearing, with what happened and what the note should read
-- after, plus `Alt:`s waiting for their `Confirm:` (see NoteInbox). The
-- add-on can't write notes, so the officer retypes each in the game's
-- guild roster.
local Theme = addon.Theme

local NoteRequestsPage = {
    ROW_HEIGHT = 22,
    NAME_HEIGHT = 30,
    SCROLL_STEP = 44,
    VIEWPORT = 560,
    INTRO = "Notes are how members without the add-on ask for changes. Clear each one below in the game's"
        .. " guild roster: the add-on can't write notes.",
}
addon.NoteRequestsPage = NoteRequestsPage

local Page = {}
Page.__index = Page

-- options.rows() -> the page's rows (NoteInbox.PageRows), or nil outside a
-- guild.
function NoteRequestsPage.Create(content, ui, options)
    local page = setmetatable({ content = content, ui = ui, options = options or {} }, Page)
    page:build()
    page:Refresh()
    return page
end

local COLORS = { name = "text", line = "muted", should = "gold", empty = "muted" }

function Page:build()
    local ui, content = self.ui, self.content
    self.intro = ui:Text(content, NoteRequestsPage.INTRO, "regular", "body", "muted")
    self.intro:SetPoint("TOPLEFT", content, "TOPLEFT", 0, 0)
    self.intro:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    self.intro:SetJustifyH("LEFT")
    self.list = ui:PooledList(content, {
        height = function(row)
            return row.kind == "name" and NoteRequestsPage.NAME_HEIGHT or NoteRequestsPage.ROW_HEIGHT
        end,
        step = NoteRequestsPage.SCROLL_STEP,
        viewport = NoteRequestsPage.VIEWPORT,
        build = function(kind, parent)
            local frame = ui:frame("Frame", parent)
            frame.text = ui:Text(frame, "", kind == "name" and "semibold" or "regular", "body",
                COLORS[kind] or "text")
            frame.text:SetPoint("LEFT", frame, "LEFT", kind == "name" and 0 or Theme.SPACING.l, 0)
            frame.text:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
            frame.text:SetJustifyH("LEFT")
            return frame
        end,
        fill = function(frame, row)
            frame.text:SetText(row.text or "")
        end,
    })
    self.list:SetPoint("TOPLEFT", self.intro, "BOTTOMLEFT", 0, -Theme.SPACING.m)
    self.list:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", 0, 0)
end

-- Shows the notes as they are now.
function Page:Refresh()
    local ok, rows = pcall(self.options.rows or function() end)
    self.rows = ok and rows or nil
    self.list:SetRows(self.rows or { { kind = "empty", text = "Not in a guild." } })
end

-- The rows shown now, for tests.
function Page:Rows()
    return self.rows
end
