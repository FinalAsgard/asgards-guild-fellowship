local test = require("tests.test_helper")

-- Reading requests out of a guild note, and the note with them taken out.
local function load()
    return test.newAddon("Core/NoteRequests.lua").NoteRequests
end

local function kinds(requests)
    local parts = {}
    local index
    for index = 1, #requests do
        table.insert(parts, requests[index].kind .. "=" .. requests[index].text)
    end
    return table.concat(parts, "; ")
end

test.test("every keyword is read, in any case", function()
    local NoteRequests = load()

    test.assertEqual("alias=Michael Knight", kinds(NoteRequests.Parse("Alias: Michael Knight")))
    test.assertEqual("discord=michael.k", kinds(NoteRequests.Parse("DISCORD: michael.k")))
    test.assertEqual("discord=Zel windran", kinds(NoteRequests.Parse("Discord: Zel windran")), "an alias has spaces")
    test.assertEqual("discord=Zel; alias=Knight", kinds(NoteRequests.Parse("Discord: Zel Alias: Knight")))
    test.assertEqual("discordId=123456789", kinds(NoteRequests.Parse("discordid:123456789")))
    test.assertEqual("discordId=FinalAsgard", kinds(NoteRequests.Parse("Discord ID: FinalAsgard")))
    test.assertEqual("discordId=FinalAsgard", kinds(NoteRequests.Parse("tank Discord Id:FinalAsgard")))
    test.assertEqual("discord=Idris", kinds(NoteRequests.Parse("Discord: Idris")), "an alias starting with Id")
    test.assertEqual("alt=Kitt-Area52", kinds(NoteRequests.Parse("Alt: Kitt-Area52")))
    test.assertEqual("alt=Kitt", kinds(NoteRequests.Parse("main: Kitt")))
    test.assertEqual("confirm=Michael", kinds(NoteRequests.Parse("Confirm: Michael")))
    test.assertEqual("alias=", kinds(NoteRequests.Parse("Alias:")), "an empty alias clears it")
end)

test.test("the old spellings are read", function()
    local NoteRequests = load()

    test.assertEqual("alt=Kitt", kinds(NoteRequests.Parse(">Kitt")))
    test.assertEqual("alias=Hoff", kinds(NoteRequests.Parse("raider @Hoff likes cars")))
    test.assertEqual("selfMain=", kinds(NoteRequests.Parse("^ the real one")))
    test.assertEqual("alt=Kitt", kinds(NoteRequests.Parse("Main: >Kitt")), "a label and its symbol are one")
    test.assertEqual("", kinds(NoteRequests.Parse("tank ^ not first")), "^ counts only first")
end)

test.test("keywords need a word boundary", function()
    local NoteRequests = load()

    test.assertEqual("", kinds(NoteRequests.Parse("Domain: things")))
    test.assertEqual("", kinds(NoteRequests.Parse("raid2main: Kitt")))
    test.assertEqual("", kinds(NoteRequests.Parse("me@home")), "an @ inside a word")
    test.assertEqual("", kinds(NoteRequests.Parse("a>b")))
    test.assertEqual("alt=Kitt", kinds(NoteRequests.Parse("(main: Kitt)")))
end)

test.test("several requests in one note, each value ending at the next keyword or line", function()
    local NoteRequests = load()

    test.assertEqual("alias=Hoff; discord=hoff.d; alt=Kitt",
        kinds(NoteRequests.Parse("Alias: Hoff Discord: hoff.d Alt: Kitt")))
    test.assertEqual("alias=Michael Knight; confirm=Devon",
        kinds(NoteRequests.Parse("Alias: Michael Knight\nConfirm: Devon")))
    test.assertEqual("alias=First", kinds(NoteRequests.Parse("Alias: First Alias: Second")), "the first counts")
end)

test.test("Forever's two-part names are read whole", function()
    local NoteRequests = load()

    test.assertEqual("alt=Tool Box", kinds(NoteRequests.Parse("Alt: Tool Box", { twoPartNames = true })))
    test.assertEqual("alt=Tool", kinds(NoteRequests.Parse("Alt: Tool Box")), "one word on Retail")
    test.assertEqual("confirm=Tool Box; alias=Toolie",
        kinds(NoteRequests.Parse("Confirm: Tool Box Alias: Toolie", { twoPartNames = true })))
end)

test.test("the note with its requests taken out keeps everything else", function()
    local NoteRequests = load()
    local note = "Married to Bonnie. Alias: Michael Knight\nAlt: Kitt crafts swords"

    local requests = NoteRequests.Parse(note)
    test.assertEqual("Married to Bonnie.\ncrafts swords", NoteRequests.Without(note, requests))
    local only = { requests[2] }
    test.assertEqual("Married to Bonnie. Alias: Michael Knight\ncrafts swords", NoteRequests.Without(note, only))
    test.assertEqual("raider likes cars", NoteRequests.Without("raider @Hoff likes cars",
        NoteRequests.Parse("raider @Hoff likes cars")))
    test.assertEqual("the real one", NoteRequests.Without("^ the real one", NoteRequests.Parse("^ the real one")))
end)
