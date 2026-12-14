return {
    "yetone/avante.nvim",
    -- mega.cmdparse/mega.logging are mandatory deps of current avante.nvim,
    -- but the LazyVim extra doesn't declare them yet
    dependencies = {
        { "ColinKennedy/mega.cmdparse", dependencies = { "ColinKennedy/mega.logging" } },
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
