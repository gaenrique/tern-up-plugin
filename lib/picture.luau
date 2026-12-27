-- What kind of picture some bytes are, and its size.
local rules = require("../generated/rules")

local picture = {}

-- The largest that Tern can show in a panel.
local SIDE, PIXELS = 4096, 16777216

export type Info = { type: string, width: number, height: number }

local function png(b: string): (number?, number?)
	if #b >= 24 and b:sub(13, 16) == "IHDR" then
		return string.unpack(">I4I4", b, 17)
	end
	return nil
end

local function gif(b: string): (number?, number?)
	if #b >= 10 then
		return string.unpack("<I2I2", b, 7)
	end
	return nil
end

local function jpeg(b: string): (number?, number?)
	local at = 3
	while at + 8 <= #b and b:byte(at) == 0xFF do
		local marker = b:byte(at + 1)
		if marker == 0xFF then
			at += 1
		elseif marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
			local height, width = string.unpack(">I2I2", b, at + 5)
			return width, height
		else
			at += 2 + string.unpack(">I2", b, at + 2)
		end
	end
	return nil
end

local function webp(b: string): (number?, number?)
	local kind = b:sub(13, 16)
	if #b < 30 then
		return nil
	elseif kind == "VP8X" then
		local w, w2, h, h2 = string.unpack("<I2BI2B", b, 25)
		return w + w2 * 65536 + 1, h + h2 * 65536 + 1
	elseif kind == "VP8L" then
		local bits = string.unpack("<I4", b, 22)
		return bit32.band(bits, 0x3FFF) + 1, bit32.band(bit32.rshift(bits, 14), 0x3FFF) + 1
	elseif kind == "VP8 " then
		local w, h = string.unpack("<I2I2", b, 27)
		return bit32.band(w, 0x3FFF), bit32.band(h, 0x3FFF)
	end
	return nil
end

-- Goes by the contents, never by the name. Nil for anything that is no picture.
function picture.info(bytes: string): Info?
	local kind, width, height
	if bytes:sub(1, 8) == "\x89PNG\r\n\x1a\n" then
		kind, width, height = "image/png", png(bytes)
	elseif bytes:sub(1, 3) == "\xff\xd8\xff" then
		kind, width, height = "image/jpeg", jpeg(bytes)
	elseif bytes:match("^GIF8[79]a") then
		kind, width, height = "image/gif", gif(bytes)
	elseif bytes:sub(1, 4) == "RIFF" and bytes:sub(9, 12) == "WEBP" then
		kind, width, height = "image/webp", webp(bytes)
	end
	if not kind or not width or not height or width < 1 or height < 1 then
		return nil
	end
	return { type = kind, width = width, height = height }
end

-- Why tern-up would not take this picture, or nil.
function picture.problem(bytes: string, is_screenshot: boolean): string?
	local limits = rules.limits
	local info = picture.info(bytes)
	if #bytes > limits.image_bytes then
		return `It is {string.format("%.1f", #bytes / 1048576)} MB. tern-up takes at most {limits.image_bytes // 1048576} MB.`
	elseif not info then
		return "This is no PNG, JPEG, WebP or GIF picture."
	elseif is_screenshot and (info.width < limits.image_min_width or info.height < limits.image_min_height) then
		return `It is too small. tern-up needs at least {limits.image_min_width} × {limits.image_min_height}.`
	end
	return nil
end

function picture.can_show(info: Info): boolean
	return info.width <= SIDE and info.height <= SIDE and info.width * info.height <= PIXELS
end

return picture
