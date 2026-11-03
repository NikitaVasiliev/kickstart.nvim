return {
  {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = { "markdown" },
    dependencies = {
      "nvim-treesitter/nvim-treesitter",
      "nvim-mini/mini.nvim",
    },
    ---@module "render-markdown"
    ---@type render.md.UserConfig
    opts = {
      -- Fenced Markdown examples are code, including table-shaped content.
      nested = false,
      -- Keep the reading view stable until insert/visual mode is requested.
      anti_conceal = { disabled_modes = { "n" } },
      win_options = { concealcursor = { rendered = "nc" } },
    },
    keys = {
      {
        "<leader>mt",
        function()
          require("md_table_edit").open()
        end,
        ft = "markdown",
        desc = "Open Markdown table reader/editor",
      },
      {
        "<leader>mr",
        function()
          require("render-markdown").toggle()
        end,
        ft = "markdown",
        desc = "Toggle Markdown rendering",
      },
    },
    config = function(_, opts)
      require("render-markdown").setup(opts)
      require("md_table_wrap").setup()
    end,
  },
  {
    "nvim-treesitter/nvim-treesitter",
    opts = function(_, opts)
      opts.ensure_installed = opts.ensure_installed or {}
      vim.list_extend(opts.ensure_installed, {
        "markdown",
        "markdown_inline",
        "html",
        "yaml",
      })
    end,
  },
}
