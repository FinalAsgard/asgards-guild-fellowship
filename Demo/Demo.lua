local _, addon = ...

-- Dev build only: `/agfdev demo` turns demo mode on (DemoMode) and opens
-- its panel (DemoPanel); `/agfdev demo off` turns it off. Loaded after the
-- add-on's main file, from the modules it hands out on `addon`. The scenes
-- are the dev build's stand-in commands, run against the fake guild.
if not addon.Identity.isDev or addon.router == nil or addon.comm == nil or addon.rosterController == nil then
    return
end

local client, router = addon.client, addon.router

local function say(text)
    client:Print(addon.Identity.chatPrefix .. " " .. text)
end

local demo = addon.DemoMode.Create({
    client = client,
    comm = addon.comm,
    controller = addon.rosterController,
    sync = addon.cardSync,
    profile = addon.clientProfile.id,
    print = say,
    changed = function()
        addon.rosterController:Invalidate()
    end,
})
addon.demoMode = demo

local function command(text)
    return function()
        router:Execute(text)
    end
end

local panel = addon.DemoPanel.Create(client, {
    scenes = {
        { label = "Greet prompts", hint = "A greet prompt in each group friend tier's look.",
            run = command("greettest") },
        { label = "Greet prompts in Slow mode", hint = "Frequent and Top 5 prompts held, counting down.",
            run = command("greettest hold") },
        { label = "LFG board and drawer", hint = "Parties on the Guild LFG Board, one that matches you, an"
            .. " Ask to join request and the slot question.", run = command("lfgtest") },
        { label = "Recruitment ads", hint = "The Recruitment window's Advertised Zones, filled.",
            run = command("adstest") },
        { label = "Open the roster", hint = "The Guild Fellowship window.", run = function()
            addon.agfWindow:Open("roster")
        end },
    },
    isMember = function()
        return demo:IsMember()
    end,
    setMember = function(member)
        demo:SetMember(member)
    end,
    turnOff = function()
        router:Execute("demo off")
    end,
})
addon.demoPanel = panel

router:Register("demo", "demo mode for screenshots: a fake guild, and a panel of scenes; nothing is sent"
    .. " (demo off: back to your real guild)", function(arguments)
    if string.lower(arguments or "") == "off" then
        panel:Hide()
        if demo:TurnOff() then
            say("Demo mode is off. Back to your real guild.")
        else
            say("Demo mode isn't on.")
        end
        return
    end
    if demo:TurnOn() then
        say("Demo mode is on: " .. addon.DemoGuild.NAME .. ". Nothing is sent to your guild. A reload or"
            .. " /agfdev demo off ends it.")
    end
    local shown, problem = panel:Show()
    if not shown then
        say("The demo panel couldn't open: " .. tostring(problem))
    end
end)
