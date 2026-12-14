return {
    "yetone/avante.nvim",
    -- mega.cmdparse/mega.logging are mandatory deps of current avante.nvim,
    -- but the LazyVim extra doesn't declare them yet
    dependencies = {
        { "ColinKennedy/mega.cmdparse", dependencies = { "ColinKennedy/mega.logging" } },
    },
    -- The LazyVim extra's cmd list is missing the new top-level `Avante` command.
    cmd = { "Avante" },
    keys = {
        -- Avoid the deprecated :AvanteToggle alias.
        { "<leader>at", "<cmd>Avante toggle<CR>", desc = "Toggle Avante" },
        -- Same for the old history alias.
        { "<leader>ah", "<cmd>Avante resume<CR>", desc = "Avante History" },
    },
    opts = {
        provider = "openrouter",
        providers = {
            openrouter = {
                model = "openrouter/auto-code",
            },
        },
    },
}
