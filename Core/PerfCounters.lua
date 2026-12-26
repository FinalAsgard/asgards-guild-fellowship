local _, addon = ...

-- Counts of the add-on's expensive operations since login, for `/agf
-- perf`: how often each ran, so a change that saves work shows in game.
-- Pure: never touches the game.
local PerfCounters = {
    -- Each count, in the order the probe prints them.
    COUNTS = {
        { name = "rosterReads", label = "Whole-roster reads" },
        { name = "rosterMembers", label = "Roster member lookups (game calls)" },
        { name = "rosterUpdates", label = "Roster updates heard" },
        { name = "rosterRefreshes", label = "Roster-update refresh runs" },
        { name = "scansPlanned", label = "Incremental scans planned" },
        { name = "scansSkipped", label = "Incremental scans skipped (nothing changed)" },
        { name = "mapRedraws", label = "Map redraws (full)" },
        { name = "mapRedrawsMinimap", label = "Map redraws (minimap only)" },
        { name = "chatTags", label = "Chat tags worked out" },
        { name = "chatTagHits", label = "Chat tags reused" },
        { name = "greetChecks", label = "Guild chat greet checks run" },
        { name = "greetChecksSkipped", label = "Guild chat greet checks skipped (no prompt open)" },
        { name = "cardBatches", label = "Card batches merged (guild sync and Fellowship channel)" },
        { name = "rosterRebuilds", label = "Roster rebuilds from cards" },
        { name = "rebuildsSkipped", label = "Roster rebuilds skipped (no roster cards)" },
        { name = "checksums", label = "Sync checksums computed" },
        { name = "checksumHits", label = "Sync checksum cache hits (card hashes reused)" },
        { name = "dateMessagesSent", label = "Date messages sent" },
        { name = "dateMessagesHeard", label = "Date messages heard" },
        { name = "membershipApplies", label = "Linked-guild membership applies (full)" },
        { name = "membershipAppliesBatch", label = "Linked-guild membership applies (batch only)" },
        { name = "membershipAppliesSkipped", label = "Linked-guild membership batches skipped (our guild only)" },
        { name = "logCompacted", label = "Guild Log cards compacted" },
        { name = "rankFlagReads", label = "Guild rank flag reads (game calls)" },
        { name = "orphanPasses", label = "Orphan-check passes" },
        { name = "orphanSteps", label = "Orphan-check steps" },
        { name = "longestStepMs", label = "Longest orphan-check step (ms)" },
        { name = "tailsDeferred", label = "Scan tail runs held back (combat or instance)" },
    },
}
addon.PerfCounters = PerfCounters

local counts = {}

-- Adds `amount` (1 without it) to the count `name`.
function PerfCounters.Bump(name, amount)
    counts[name] = (counts[name] or 0) + (amount or 1)
end

-- Keeps the largest `value` seen for `name`.
function PerfCounters.Max(name, value)
    if type(value) == "number" and value > (counts[name] or 0) then
        counts[name] = value
    end
end

-- The count `name`, 0 when it never ran.
function PerfCounters.Get(name)
    return counts[name] or 0
end

-- Starts every count again from 0.
function PerfCounters.Reset()
    counts = {}
end

-- What `/agf perf` prints. `usage` is the client's AddOnUsage: { memoryKB?,
-- cpuMs?, profiling, profilingHint?, recentMs?, sessionMs? }, nil where the
-- client can't report it; `profiling` is whether CPU profiling is on.
function PerfCounters.Lines(usage)
    local lines = {}
    if type(usage.memoryKB) == "number" then
        if usage.memoryKB >= 1024 then
            table.insert(lines, string.format("Memory: %.1f MB", usage.memoryKB / 1024))
        else
            table.insert(lines, string.format("Memory: %.0f KB", usage.memoryKB))
        end
    else
        table.insert(lines, "Memory: unavailable on this client")
    end
    if type(usage.recentMs) == "number" or type(usage.sessionMs) == "number" then
        table.insert(lines, string.format("CPU per frame (game's add-on profiler): %.3f ms recently, %.3f ms" ..
            " this session", usage.recentMs or 0, usage.sessionMs or 0))
    end
    if usage.profiling and type(usage.cpuMs) == "number" then
        table.insert(lines, string.format("CPU since profiling began: %.0f ms", usage.cpuMs))
    elseif usage.profiling then
        table.insert(lines, "CPU: unavailable on this client")
    else
        table.insert(lines, "CPU: profiling is off" ..
            (usage.profilingHint and ("; turn it on with " .. usage.profilingHint .. " and reload") or ""))
    end
    table.insert(lines, "Since login:")
    local index
    for index = 1, #PerfCounters.COUNTS do
        local count = PerfCounters.COUNTS[index]
        local value = PerfCounters.Get(count.name)
        if count.name == "longestStepMs" then
            value = string.format("%.1f", value)
        end
        table.insert(lines, "  " .. count.label .. ": " .. value)
    end
    return lines
end
