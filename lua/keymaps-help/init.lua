local M = {}

local state = {
    buf = -1,
    win = -1,
}

local defaults = {
    show_on_startup = true,
    keys = { '?', '<C-/>' },
    readme_path = vim.fn.stdpath('config') .. '/README.md',
}

local config = vim.deepcopy(defaults)

local function find_readme()
    local path = config.readme_path
    if vim.fn.filereadable(path) == 1 then
        return path
    end
    return nil
end

--- Parse markdown tables from README.md into structured sections
--- @return table[] { { heading = string, rows = { {key, action, mode}, ... } }, ... }
local function parse_keymaps(readme_path)
    local lines = vim.fn.readfile(readme_path)
    local in_keymaps = false
    local sections = {}
    local current_section = nil

    for _, line in ipairs(lines) do
        if in_keymaps then
            -- Stop at the next ## heading (not ### or deeper)
            if line:match('^## ') then
                break
            end

            -- Section heading (### or ####)
            local heading = line:match('^###+ (.+)$')
            if heading then
                current_section = { heading = heading, rows = {} }
                table.insert(sections, current_section)
            elseif current_section then
                -- Parse table rows (skip header and separator lines)
                -- Match any content between | | | including multiple keys like `<` / `>`
                local key, action, mode = line:match('^|%s*(.-)%s*|%s*(.-)%s*|%s*(%S+)%s*|$')
                if key and action and mode and not key:match('^%-+$') then
                    -- Remove backticks from key if present
                    key = key:gsub('`', '')
                    table.insert(current_section.rows, { key = key, action = vim.trim(action), mode = mode })
                end
            end
        else
            local heading = line:match('^## (.+)$')
            if heading and (heading:lower():match('keymaps') or heading:lower():match('key mappings')) then
                in_keymaps = true
            end
        end
    end

    return sections
end

--- Render structured sections into formatted lines with highlight info
--- @param sections table[] from parse_keymaps
--- @param win_width number available width
--- @return table { lines = string[], highlights = { {line, col_start, col_end, hl_group}[], ... } }
local function render_keymaps(sections, win_width)
    -- Calculate max column widths across all sections
    local max_key = 0
    local max_action = 0
    for _, section in ipairs(sections) do
        for _, row in ipairs(section.rows) do
            max_key = math.max(max_key, #row.key)
            max_action = math.max(max_action, #row.action)
        end
    end

    local pad = 2 -- padding between columns
    local indent = 4 -- left indent

    local lines = {}
    local highlights = {}

    for i, section in ipairs(sections) do
        if i > 1 then
            table.insert(lines, '')
        end

        -- Section header: ╭─ SectionName ─...─╮
        local header_text = '─ ' .. section.heading .. ' '
        local remaining = win_width - indent - #header_text - 2 -- 2 for ╭ and ╮
        if remaining < 3 then remaining = 3 end
        local header_line = string.rep(' ', indent) .. '╭' .. header_text .. string.rep('─', remaining) .. '╮'
        local line_idx = #lines
        table.insert(lines, header_line)
        table.insert(highlights, { line_idx, 0, #header_line, 'Title' })

        -- Empty line after header
        table.insert(lines, '')

        -- Table rows
        for _, row in ipairs(section.rows) do
            local key_padded = row.key .. string.rep(' ', max_key - #row.key)
            local action_padded = row.action .. string.rep(' ', max_action - #row.action)
            local formatted = string.rep(' ', indent)
                .. key_padded
                .. string.rep(' ', pad)
                .. action_padded
                .. string.rep(' ', pad)
                .. row.mode

            line_idx = #lines
            table.insert(lines, formatted)

            -- Highlight key (Special)
            local key_start = indent
            local key_end = indent + #row.key
            table.insert(highlights, { line_idx, key_start, key_end, 'Special' })

            -- Highlight mode (Comment)
            local mode_start = indent + max_key + pad + max_action + pad
            local mode_end = mode_start + #row.mode
            table.insert(highlights, { line_idx, mode_start, mode_end, 'Comment' })
        end
    end

    -- Trailing empty line
    table.insert(lines, '')

    return { lines = lines, highlights = highlights }
end

local function create_float(content_lines, highlights)
    local width = math.floor(vim.o.columns * 0.8)
    local height = math.floor(vim.o.lines * 0.8)
    local col = math.floor((vim.o.columns - width) / 2)
    local row = math.floor((vim.o.lines - height) / 2)

    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, content_lines)
    vim.bo[buf].modifiable = false
    vim.bo[buf].bufhidden = 'wipe'

    local win = vim.api.nvim_open_win(buf, true, {
        relative = 'editor',
        width = width,
        height = height,
        col = col,
        row = row,
        style = 'minimal',
        border = 'rounded',
        title = { { ' q ', 'Special' }, { '/', 'FloatBorder' }, { ' Esc ', 'Special' }, { ' to close ', 'Comment' } },
        title_pos = 'center',
    })

    -- Apply extmark highlights
    if highlights then
        local ns = vim.api.nvim_create_namespace('keymaps_help')
        for _, hl in ipairs(highlights) do
            local hl_line, hl_col_start, hl_col_end, hl_group = hl[1], hl[2], hl[3], hl[4]
            vim.api.nvim_buf_set_extmark(buf, ns, hl_line, hl_col_start, {
                end_col = hl_col_end,
                hl_group = hl_group,
            })
        end
    end

    -- Close keybindings
    local close_keys = { 'q', '<Esc>', '?', '<C-/>' }
    for _, key in ipairs(close_keys) do
        vim.keymap.set('n', key, function()
            if vim.api.nvim_win_is_valid(win) then
                vim.api.nvim_win_close(win, true)
            end
        end, { buffer = buf, nowait = true })
    end

    state.buf = buf
    state.win = win
end

function M.toggle()
    -- If window is open, close it
    if vim.api.nvim_win_is_valid(state.win) then
        vim.api.nvim_win_close(state.win, true)
        return
    end

    local readme_path = find_readme()
    if not readme_path then
        create_float({ '', '  README.md not found', '' })
        return
    end

    local sections = parse_keymaps(readme_path)
    if #sections == 0 then
        create_float({ '', '  No keymaps section found in README.md', '' })
        return
    end

    local width = math.floor(vim.o.columns * 0.8)
    local rendered = render_keymaps(sections, width)
    create_float(rendered.lines, rendered.highlights)
end

function M.setup(opts)
    config = vim.tbl_deep_extend('force', defaults, opts or {})

    -- Set up keybindings
    for _, key in ipairs(config.keys) do
        vim.keymap.set('n', key, M.toggle, { desc = 'Toggle keymaps help' })
    end

    -- Auto-show on startup
    if config.show_on_startup then
        vim.api.nvim_create_autocmd('VimEnter', {
            callback = function()
                vim.defer_fn(M.toggle, 50)
            end,
            once = true,
        })
    end
end

return M
