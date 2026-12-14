-- Draws the new window's textures into Media/Textures as uncompressed
-- 32-bit TGA files, which every supported client loads. Run from the repo
-- root after changing a shape or a color here:
--
--   luajit tools/make-textures.lua
--
-- Each texture is drawn by a function of the pixel's center that gives its
-- color and coverage (0 to 1), sampled 4x4 per pixel so edges are smooth.
-- White textures are tinted in game (SetVertexColor), so one shape serves
-- every color.

local OUT = "Media/Textures/"
local SAMPLES = 4

local function clamp(value)
    if value < 0 then
        return 0
    elseif value > 1 then
        return 1
    end
    return value
end

-- Writes a width x height TGA, drawing each pixel with `shade(x, y)` (x and y
-- in pixels from the top-left) -> r, g, b, coverage, all 0 to 1.
local function write(name, width, height, shade)
    local rows = {}
    local y
    -- TGA rows run bottom to top unless the descriptor says otherwise; the
    -- descriptor below sets top-left origin, so rows go top to bottom.
    for y = 0, height - 1 do
        local row = {}
        local x
        for x = 0, width - 1 do
            local r, g, b, a = 0, 0, 0, 0
            local sy, sx
            for sy = 0, SAMPLES - 1 do
                for sx = 0, SAMPLES - 1 do
                    local pr, pg, pb, pa = shade(x + (sx + 0.5) / SAMPLES, y + (sy + 0.5) / SAMPLES)
                    pa = clamp(pa)
                    r, g, b, a = r + pr * pa, g + pg * pa, b + pb * pa, a + pa
                end
            end
            local count = SAMPLES * SAMPLES
            -- Color is averaged over the covered samples (straight alpha).
            if a > 0 then
                r, g, b = r / a, g / a, b / a
            end
            a = a / count
            row[#row + 1] = string.char(
                math.floor(clamp(b) * 255 + 0.5),
                math.floor(clamp(g) * 255 + 0.5),
                math.floor(clamp(r) * 255 + 0.5),
                math.floor(clamp(a) * 255 + 0.5)
            )
        end
        rows[#rows + 1] = table.concat(row)
    end
    local header = string.char(
        0, 0, 2, -- no id, no color map, uncompressed true color
        0, 0, 0, 0, 0, -- color map spec
        0, 0, 0, 0, -- x and y origin
        width % 256, math.floor(width / 256),
        height % 256, math.floor(height / 256),
        32, -- bits per pixel
        8 + 32 -- 8 alpha bits, top-left origin
    )
    -- Written beside it first, so a failed write never leaves half a
    -- texture in its place.
    local temporary = OUT .. name .. ".tmp"
    local handle = assert(io.open(temporary, "wb"))
    local written, writeError = handle:write(header, table.concat(rows))
    local closed, closeError = handle:close()
    if not written or not closed then
        os.remove(temporary)
        error("couldn't write " .. OUT .. name .. ": " .. tostring(writeError or closeError))
    end
    os.remove(OUT .. name)
    assert(os.rename(temporary, OUT .. name))
    print("wrote " .. OUT .. name)
end

local function inside(value)
    return value and 1 or 0
end

-- Whether (x, y) is within the rounded rectangle 0..width x 0..height with
-- corner `radius`.
local function inRoundedRect(x, y, width, height, radius)
    local cx = math.min(math.max(x, radius), width - radius)
    local cy = math.min(math.max(y, radius), height - radius)
    local dx, dy = x - cx, y - cy
    return x >= 0 and y >= 0 and x <= width and y <= height and dx * dx + dy * dy <= radius * radius
end

-- A white disc filling the texture. Its four quarters are the corners of
-- every rounded shape, and the whole of it is a round knob or dot.
write("Rounded.tga", 64, 64, function(x, y)
    local dx, dy = x - 32, y - 32
    return 1, 1, 1, inside(dx * dx + dy * dy <= 32 * 32)
end)

-- The window's diagonal sweep: dark green at the top-left corner, fading to
-- nothing by three quarters of the way across, laid over the window's gray.
-- The window is one fixed size, so the texture is drawn in window pixels
-- (1100x680) and its rounded corners stay round once stretched over it.
local WINDOW_WIDTH, WINDOW_HEIGHT, WINDOW_RADIUS = 1100, 680, 12
local SWEEP_SIZE = 512
write("Sweep.tga", SWEEP_SIZE, SWEEP_SIZE, function(x, y)
    local wx, wy = x / SWEEP_SIZE * WINDOW_WIDTH, y / SWEEP_SIZE * WINDOW_HEIGHT
    -- How far along the top-left to bottom-right diagonal, 0 to 1.
    local along = (wx * WINDOW_WIDTH + wy * WINDOW_HEIGHT) / (WINDOW_WIDTH * WINDOW_WIDTH + WINDOW_HEIGHT * WINDOW_HEIGHT)
    local fade = clamp(1 - along / 0.75)
    -- Eased, so the green lingers near the corner and thins out smoothly.
    fade = fade * fade * (3 - 2 * fade)
    local covered = inRoundedRect(wx, wy, WINDOW_WIDTH, WINDOW_HEIGHT, WINDOW_RADIUS)
    return 0.06, 0.22, 0.13, inside(covered) * fade * 0.85
end)

-- The placeholder tree: three stacked tiers of `r, g, b` and a brown trunk,
-- until final art is made.
local function tree(r, g, b)
    return function(x, y)
        if x >= 28 and x <= 36 and y >= 46 and y <= 58 then
            return 0.42, 0.29, 0.17, 1
        end
        local tiers = { { top = 4, bottom = 24, half = 14 }, { top = 14, bottom = 36, half = 20 },
            { top = 24, bottom = 48, half = 26 } }
        local index
        for index = 1, #tiers do
            local tier = tiers[index]
            if y >= tier.top and y <= tier.bottom then
                local half = (y - tier.top) / (tier.bottom - tier.top) * tier.half
                if math.abs(x - 32) <= half then
                    return r, g, b, 1
                end
            end
        end
        return 0, 0, 0, 0
    end
end
write("Tree.tga", 64, 64, tree(0.28, 0.66, 0.38))
-- The Dev build's: red, so it's never taken for the release.
write("TreeDev.tga", 64, 64, tree(0.84, 0.24, 0.22))

-- A white gear: a ring with eight teeth and a hole in the middle.
write("Gear.tga", 32, 32, function(x, y)
    local dx, dy = x - 16, y - 16
    local distance = math.sqrt(dx * dx + dy * dy)
    local angle = math.atan2(dy, dx)
    -- Teeth: where the angle is near one of eight spokes.
    local spoke = math.abs(((angle / (2 * math.pi) * 8) % 1) - 0.5)
    local outer = spoke > 0.25 and 14 or 11
    return 1, 1, 1, inside(distance <= outer and distance >= 4.5)
end)

-- A white X: two thick strokes corner to corner.
write("Close.tga", 32, 32, function(x, y)
    local function nearLine(px, py, ax, ay, bx, by)
        local vx, vy = bx - ax, by - ay
        local t = clamp(((px - ax) * vx + (py - ay) * vy) / (vx * vx + vy * vy))
        local cx, cy = ax + t * vx - px, ay + t * vy - py
        return cx * cx + cy * cy <= 2.2 * 2.2
    end
    return 1, 1, 1, inside(nearLine(x, y, 8, 8, 24, 24) or nearLine(x, y, 24, 8, 8, 24))
end)

-- A soft white glow, brightest in the middle, for highlights.
write("Glow.tga", 64, 64, function(x, y)
    local dx, dy = (x - 32) / 32, (y - 32) / 32
    local fade = clamp(1 - math.sqrt(dx * dx + dy * dy))
    return 1, 1, 1, fade * fade
end)

-- A white five-pointed star, point up, for top group friends.
local STAR = {}
do
    local point
    for point = 0, 9 do
        local angle = -math.pi / 2 + point * math.pi / 5
        local reach = point % 2 == 0 and 14 or 5.6
        STAR[#STAR + 1] = { 16 + reach * math.cos(angle), 16.5 + reach * math.sin(angle) }
    end
end
write("Star.tga", 32, 32, function(x, y)
    -- Inside the outline by the even-odd rule.
    local within = false
    local index
    local previous = STAR[#STAR]
    for index = 1, #STAR do
        local current = STAR[index]
        if (current[2] > y) ~= (previous[2] > y)
            and x < (previous[1] - current[1]) * (y - current[2]) / (previous[2] - current[2]) + current[1]
        then
            within = not within
        end
        previous = current
    end
    return 1, 1, 1, inside(within)
end)

-- A white crown, for the party's leader: a band with three points above it.
write("Crown.tga", 32, 32, function(x, y)
    if x >= 5 and x <= 27 and y >= 20 and y <= 26 then
        return 1, 1, 1, 1
    end
    local points = { 6, 16, 26 }
    local index
    for index = 1, #points do
        -- Each point narrows from its base on the band to a tip at y = 7.
        local half = (y - 7) / 13 * 5.5
        if y >= 7 and y < 21 and math.abs(x - points[index]) <= half then
            return 1, 1, 1, 1
        end
    end
    return 0, 0, 0, 0
end)

-- A white person, for role tiles where any role will do: a round head over
-- rounded shoulders.
write("Person.tga", 32, 32, function(x, y)
    local hx, hy = x - 16, y - 10
    if hx * hx + hy * hy <= 5.5 * 5.5 then
        return 1, 1, 1, 1
    end
    local sx, sy = (x - 16) / 11, (y - 29) / 11
    return 1, 1, 1, inside(y <= 28 and sx * sx + sy * sy <= 1)
end)

-- A white dungeon gate, for dungeons the game gives no icon for: an arched
-- doorway in a square of stone.
write("Dungeon.tga", 64, 64, function(x, y)
    local inWall = x >= 6 and x <= 58 and y >= 8 and y <= 58
    local ax, ay = (x - 32) / 14, (y - 30) / 14
    local inDoor = x >= 18 and x <= 46 and y >= 30 and y <= 58 or (y < 30 and ax * ax + ay * ay <= 1)
    return 1, 1, 1, inside(inWall and not inDoor)
end)

-- Whether (px, py) is within `radius` of the segment from (ax, ay) to
-- (bx, by).
local function nearSegment(px, py, ax, ay, bx, by, radius)
    local vx, vy = bx - ax, by - ay
    local t = clamp(((px - ax) * vx + (py - ay) * vy) / (vx * vx + vy * vy))
    local cx, cy = ax + t * vx - px, ay + t * vy - py
    return cx * cx + cy * cy <= radius * radius
end

-- The role icons, for the small role tiles too small for a role's name.

-- A white shield, for Tank: a flat top whose sides curve in to a point.
write("Shield.tga", 32, 32, function(x, y)
    if y < 4 or y > 29 then
        return 0, 0, 0, 0
    end
    local half = 11
    if y > 13 then
        local down = (y - 13) / 16
        half = 11 * math.sqrt(math.max(1 - down * down, 0))
    end
    return 1, 1, 1, inside(math.abs(x - 16) <= half)
end)

-- A white cross, for Healer: a thick plus.
write("Cross.tga", 32, 32, function(x, y)
    local across = math.abs(x - 16) <= 4.5 and y >= 4 and y <= 28
    local down = math.abs(y - 16) <= 4.5 and x >= 4 and x <= 28
    return 1, 1, 1, inside(across or down)
end)

-- A white sword, for DPS: a diagonal blade, a crossguard, a grip and a
-- round pommel.
write("Sword.tga", 32, 32, function(x, y)
    local blade = nearSegment(x, y, 26, 6, 12, 20, 2.6)
    local guard = nearSegment(x, y, 8, 16, 16, 24, 2)
    local grip = nearSegment(x, y, 12, 20, 7, 25, 1.8)
    local px, py = x - 6, y - 26
    return 1, 1, 1, inside(blade or guard or grip or px * px + py * py <= 2.8 * 2.8)
end)

-- A white bin, for deleting: a lid with a handle over a tapered can with
-- two slits.
write("Trash.tga", 32, 32, function(x, y)
    local lid = x >= 6 and x <= 26 and y >= 7 and y <= 9.5
    local handle = x >= 13 and x <= 19 and y >= 4 and y <= 7
    local inset = (y - 11) / 17 * 2
    local can = y >= 11 and y <= 28 and x >= 8 + inset and x <= 24 - inset
    local slit = y >= 14 and y <= 25 and (math.abs(x - 13.5) <= 0.9 or math.abs(x - 18.5) <= 0.9)
    return 1, 1, 1, inside(lid or handle or (can and not slit))
end)

-- A white pencil, for Edit: a diagonal shaft from a pointed tip at the
-- bottom left to a square end at the top right.
write("Pencil.tga", 32, 32, function(x, y)
    local shaft = nearSegment(x, y, 11, 21, 23, 9, 3.4)
    -- The tip: a triangle from the shaft's end to a point.
    local tx, ty = x - 5, 27 - y
    local tip = tx >= 0 and ty >= 0 and tx + ty <= 9 and math.abs(tx - ty) <= (9 - tx - ty) * 0.9
    return 1, 1, 1, inside(shaft or tip)
end)

-- White from clear at the top to solid at the bottom, tinted to fade a
-- scrolling list's last row into the panel under it.
write("Fade.tga", 8, 32, function(_, y)
    return 1, 1, 1, y / 32
end)

-- White diagonal stripes that tile, for a hatched region (the guild's
-- minimum wait on a timer's track).
write("Hatch.tga", 16, 16, function(x, y)
    local along = (x + y) % 8
    return 1, 1, 1, inside(along < 3)
end)

-- A white speech bubble, for Whisper: a round bubble with a tail at the
-- bottom left.
write("Chat.tga", 32, 32, function(x, y)
    local dx, dy = (x - 16.5) / 12, (y - 14) / 10
    local bubble = dx * dx + dy * dy <= 1
    local tail = nearSegment(x, y, 9, 21, 5, 28, 2.4)
    return 1, 1, 1, inside(bubble or tail)
end)

-- A white chevron pointing right, for Open.
write("Chevron.tga", 32, 32, function(x, y)
    return 1, 1, 1, inside(nearSegment(x, y, 12, 7, 21, 16, 2.4) or nearSegment(x, y, 21, 16, 12, 25, 2.4))
end)

-- A white ring with an exclamation mark, for a placement flag (tinted red).
write("Flag.tga", 32, 32, function(x, y)
    local dx, dy = x - 16, y - 16
    local distance = math.sqrt(dx * dx + dy * dy)
    local ring = distance <= 13.5 and distance >= 10.5
    local stroke = nearSegment(x, y, 16, 9, 16, 17, 1.6)
    local point = (x - 16) * (x - 16) + (y - 22) * (y - 22) <= 1.8 * 1.8
    return 1, 1, 1, inside(ring or stroke or point)
end)

-- Two white rings side by side, for a listing shared with partner guilds.
write("Shared.tga", 32, 32, function(x, y)
    local function ring(cx)
        local dx, dy = x - cx, y - 16
        local distance = math.sqrt(dx * dx + dy * dy)
        return distance <= 8.1 and distance >= 5.9
    end
    return 1, 1, 1, inside(ring(11.5) or ring(20.5))
end)
