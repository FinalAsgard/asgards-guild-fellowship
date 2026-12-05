local _, addon = ...

local CommandRouter = {}
addon.CommandRouter = CommandRouter

local Router = {}
Router.__index = Router

local function normalizeInput(input)
    if type(input) ~= "string" then
        return "", ""
    end

    local command, arguments = input:match("^%s*(%S*)%s*(.-)%s*$")
    return string.lower(command or ""), arguments or ""
end

function CommandRouter.Create(output)
    return setmetatable({
        commands = {},
        commandOrder = {},
        defaultCommand = "help",
        chatPrefix = addon.Identity.chatPrefix,
        output = type(output) == "function" and output or function() end,
        slashCommand = addon.Identity.slashCommand,
    }, Router)
end

-- Registers `command`. `options.hidden` leaves it out of the help list
-- (the probe commands, for troubleshooting); it still runs when typed.
function Router:Register(command, description, handler, options)
    if type(command) ~= "string" or command == "" or type(handler) ~= "function" then
        return false
    end

    command = string.lower(command)
    if self.commands[command] == nil then
        table.insert(self.commandOrder, command)
    end

    self.commands[command] = {
        description = description or "",
        handler = handler,
        hidden = type(options) == "table" and options.hidden == true,
    }
    return true
end

-- Makes a registered command run when the slash command has no arguments.
function Router:SetDefault(command)
    if type(command) ~= "string" or self.commands[string.lower(command)] == nil then
        return false
    end

    self.defaultCommand = string.lower(command)
    return true
end

-- Prints a header, then each command on its own line so the list stays
-- readable in chat. Hidden commands are left out.
function Router:PrintHelp()
    local index

    self.output(self.chatPrefix .. " Commands:")
    for index = 1, #self.commandOrder do
        local command = self.commandOrder[index]
        local route = self.commands[command]
        if not route.hidden then
            self.output("  " .. self.slashCommand .. " " .. command .. " - " .. route.description)
        end
    end
end

function Router:Execute(input)
    local command, arguments = normalizeInput(input)
    if command == "" then
        command = self.defaultCommand
    end

    local route = self.commands[command]
    if route == nil then
        self.output(self.chatPrefix .. " Unknown command '" .. command ..
            "'. Use " .. self.slashCommand .. " help.")
        return false
    end

    route.handler(arguments)
    return true
end
