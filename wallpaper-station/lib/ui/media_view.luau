--!nonstrict
local theme = require("./theme.luau")
local util = require("../util.luau")
local convert = require("../convert.luau")

local M = {}
local tr = util.tr

local SIZES = { "per_monitor", "largest", "custom" }
local DITHERS = { "sierra2_4a", "bayer", "none" }
local POSITIONS = { "center", "top", "bottom", "left", "right" }

local function card(children, width)
  return ui.column({ width = width or 760, gap = 10, padding = 18, radius = theme.radius(14), fill = theme.colors.raised, border = theme.colors.line, borderWidth = 1 }, children)
end

local function field(label, control)
  return ui.row({ gap = 10, align = "center" }, {
    ui.label({ text = label, width = 140, fontSize = theme.font.small, color = theme.colors.muted }),
    control,
  })
end

local function select(key, values, labelPrefix, current, onChange)
  local labels = {}
  for _, v in ipairs(values) do
    table.insert(labels, tr(labelPrefix .. v))
  end
  return ui.select({ key = key, options = labels, selectedIndex = math.max(0, (util.indexOf(values, current) or 1) - 1), controlSize = "sm", width = 220,
    onChange = function(i)
      onChange(values[(tonumber(i) or 0) + 1])
    end })
end

function M.defaults()
  return {
    path = "",
    start = 0,
    length = tonumber(noctalia.getConfig("convert_default_seconds")) or 6,
    fps = tonumber(noctalia.getConfig("convert_default_fps")) or 15,
    size = noctalia.getConfig("convert_default_size") or "largest",
    customWidth = tonumber(noctalia.getConfig("convert_custom_width")) or 1920,
    dither = "sierra2_4a",
    position = "center",
    loopSmooth = false,
  }
end

-- Pure estimate rows for the dialog: frames, GIF size and awww RAM per target, with warnings.
function M.estimates(c, outputs)
  local targets = convert.targets(c.size, outputs, c.customWidth)
  local frames = convert.frames(c.length, c.fps)
  local low, high = 0, 0
  for _, t in ipairs(targets) do
    local l, h = convert.estimateGifRange(t.width, t.height, frames)
    low, high = low + l, high + h
  end
  -- awww holds frames at each monitor's own size, whatever the GIF's size. The warning uses
  -- one monitor (the largest), the usual case; the total covers the GIF on every monitor.
  local all, largest = {}, nil
  for _, o in ipairs(outputs) do
    local sz = { width = o.width, height = o.height }
    table.insert(all, sz)
    if largest == nil or sz.width * sz.height > largest.width * largest.height then
      largest = sz
    end
  end
  local one = largest and { largest } or {}
  local ram = convert.estimateAwwwMb(frames, one)
  local ramAll = convert.estimateAwwwMb(frames, all)
  local ramLimit = tonumber(noctalia.getConfig("convert_warn_ram_mb")) or 1500
  local sizeLimit = (tonumber(noctalia.getConfig("convert_warn_size_mb")) or 250) * 1024 * 1024
  return {
    targets = targets, frames = frames, bytes = high, bytesLow = low, ramMb = ram, ramAllMb = ramAll,
    monitors = #all, ramWarn = ram > ramLimit, sizeWarn = high / math.max(1, #targets) > sizeLimit,
    suggestion = convert.suggest(c.length, c.fps, one, ramLimit),
  }
end

function M.converter(model, view, onClose)
  view.convert = view.convert or M.defaults()
  local c = view.convert
  local req = view.convertRequest or model.data.convert_request
  if type(req) == "table" and req.seq and req.seq ~= view.convertSeq then
    view.convertSeq = req.seq
    c.path = req.path or c.path
    view.convertKey = (view.convertKey or 0) + 1
    model.send("convert-probe", { path = c.path })
  end
  local probe = model.data.convert_probe
  local info = (type(probe) == "table" and probe.path == c.path) and probe.info or nil
  local duration = info and info.duration or 60
  local est = M.estimates(c, model.outputs())
  local rerender = view.rerender or function() end

  local infoText = tr("convert.no_info")
  if info then
    infoText = string.format("%sx%s · %.0f fps · %.1f s", tostring(info.width), tostring(info.height), info.fps or 0, info.duration or 0)
  elseif type(probe) == "table" and probe.path == c.path and probe.error then
    infoText = tr("convert.probe_failed")
  end

  local estRow = {
    ui.label({ text = tr("convert.frames", { count = est.frames }), fontSize = theme.font.small }),
    ui.label({ text = tr("convert.size", { low = util.humanBytes(est.bytesLow), high = util.humanBytes(est.bytes) }), fontSize = theme.font.small, color = est.sizeWarn and theme.colors.error or theme.colors.text }),
    ui.label({ text = est.monitors > 1 and tr("convert.ram_all", { mb = est.ramMb, all = est.ramAllMb }) or tr("convert.ram", { mb = est.ramMb }),
      fontSize = theme.font.small, color = est.ramWarn and theme.colors.error or theme.colors.text }),
  }
  local children = {
    ui.label({ text = tr("convert.title"), fontSize = theme.font.title, fontWeight = "bold" }),
    ui.row({ gap = 8, align = "center" }, {
      ui.input({ key = "conv-path-" .. tostring(view.convertKey or 0), value = c.path, placeholder = tr("convert.path"), controlSize = "sm", flexGrow = 1,
        onChange = function(t)
          c.path = t
        end,
        onSubmit = function(t)
          c.path = t
          model.send("convert-probe", { path = t })
        end }),
      ui.button({ text = tr("convert.probe"), controlSize = "sm", variant = "outline", onClick = function()
        model.send("convert-probe", { path = c.path })
      end }),
    }),
    ui.label({ text = infoText, fontSize = theme.font.small, color = theme.colors.muted }),
    field(tr("convert.start", { s = string.format("%.1f", c.start) }), ui.slider({ key = "conv-start", min = 0, max = math.max(1, duration), step = 0.5, value = c.start, width = 360, controlSize = "sm",
      onChange = function(v)
        c.start = tonumber(v) or 0
        rerender()
      end })),
    field(tr("convert.length", { s = string.format("%.1f", c.length) }), ui.slider({ key = "conv-len", min = 1, max = 30, step = 0.5, value = c.length, width = 360, controlSize = "sm",
      onChange = function(v)
        c.length = tonumber(v) or c.length
        rerender()
      end })),
    field(tr("convert.fps", { fps = c.fps }), ui.slider({ key = "conv-fps", min = 5, max = 30, step = 1, value = c.fps, width = 360, controlSize = "sm",
      onChange = function(v)
        c.fps = math.floor(tonumber(v) or c.fps)
        rerender()
      end })),
    field(tr("convert.size_label"), select("conv-size", SIZES, "settings.convert_default_size.options.", c.size, function(v)
      c.size = v
      rerender()
    end)),
  }
  if c.size == "custom" then
    table.insert(children, field(tr("convert.width"), ui.input({ key = "conv-width", value = tostring(c.customWidth), controlSize = "sm", width = 120,
      onSubmit = function(t)
        c.customWidth = tonumber(t) or c.customWidth
        rerender()
      end })))
  end
  table.insert(children, field(tr("convert.position"), select("conv-pos", POSITIONS, "convert.positions.", c.position, function(v)
    c.position = v
  end)))
  table.insert(children, field(tr("convert.quality"), select("conv-dither", DITHERS, "convert.dithers.", c.dither, function(v)
    c.dither = v
  end)))
  table.insert(children, field(tr("convert.loop"), ui.toggle({ checked = c.loopSmooth, onChange = function(v)
    c.loopSmooth = v == "true"
  end })))
  table.insert(children, ui.row({ gap = 16, align = "center" }, estRow))
  if est.suggestion and est.ramWarn then
    table.insert(children, ui.label({ text = tr("convert.suggest", { s = est.suggestion.length, fps = est.suggestion.fps }), fontSize = theme.font.small, color = theme.colors.error }))
  end
  local jobs = model.data.convert_jobs or {}
  for _, j in ipairs(jobs) do
    if j.kind == "convert" then
      table.insert(children, ui.row({ key = "job-" .. j.id, gap = 8, align = "center" }, {
        ui.label({ text = j.label or "", width = 220, maxLines = 1, fontSize = theme.font.small }),
        ui.progress({ progress = j.progress or 0, flexGrow = 1, height = 6 }),
        ui.label({ text = tr("job." .. tostring(j.state)), width = 80, fontSize = theme.font.small, color = j.state == "failed" and theme.colors.error or theme.colors.muted }),
        (j.state == "running") and ui.button({ glyph = "x", controlSize = "sm", variant = "ghost", tooltip = tr("action.stop"), onClick = function()
          model.send("convert-cancel", { id = j.id })
        end }) or ui.spacer({ width = 1 }),
      }))
    end
  end
  table.insert(children, ui.row({ gap = 8 }, {
    ui.spacer({ flexGrow = 1 }),
    ui.button({ text = tr("action.close"), variant = "ghost", onClick = onClose }),
    ui.button({ text = tr("action.start"), glyph = "movie", variant = "primary", enabled = c.path ~= "" and model.feature("converter").ok, onClick = function()
      model.send("convert-start", c)
    end }),
  }))
  return ui.scroll({ flexGrow = 1, align = "center" }, { card(children) })
end

-- Crop: the helper streams the image with a monitor-shaped box; dragging moves the box.
function M.crop(model, view, onClose)
  local c = model.data.crop
  if type(c) ~= "table" or not c.active then
    return nil
  end
  local function move(x, y)
    model.send("crop-move", { fx = tonumber(x), fy = tonumber(y) })
  end
  return ui.column({ flexGrow = 1, align = "center", justify = "center", gap = 10 }, {
    ui.label({ text = tr("crop.title", { name = c.name or "", output = c.output or "", w = c.outW or 0, h = c.outH or 0 }), fontSize = theme.font.title, fontWeight = "bold" }),
    ui.pixelStream({
      key = "crop-" .. tostring(c.seq), path = c.socket, width = c.width, height = c.height, radius = theme.radius(10), fit = "contain",
      onPointerDown = function(x, y)
        view.dragging = true
        move(x, y)
      end,
      onPointerMove = function(x, y)
        if view.dragging then
          move(x, y)
        end
      end,
      onPointerUp = function(x, y)
        view.dragging = false
        move(x, y)
      end,
      onPointerCancel = function()
        view.dragging = false
      end,
    }),
    ui.label({ text = tr("crop.hint"), fontSize = theme.font.small, color = theme.colors.muted }),
    ui.row({ gap = 8 }, {
      ui.button({ text = tr("action.cancel"), variant = "ghost", onClick = function()
        model.send("crop-cancel", {})
        onClose()
      end }),
      ui.button({ text = tr("action.apply_crop"), glyph = "crop", variant = "primary", onClick = function()
        model.send("crop-apply", {})
        onClose()
      end }),
    }),
  })
end

return M
