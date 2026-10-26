# plot_rel_bars_synth.R
#
# Relative onset-forecast skill of the synthetic truth experiments (Figure 3 at
# onset 100 per 100k, Figure S4 at onset 150).
#
# Each bar is the median over the four realisations of the metric, averaged over
# the weekly forecasts from 8 weeks before onset to the onset week and normalised
# to the no commuting – no flight configuration of the same realisation. One
# open circle per realisation is drawn on every bar. The number inside each bar
# is the number of locations scored per weekly forecast.
#
# Inputs : results/01-synth/r1/csv/rel_bars_synth.csv   (make_csv_synth.m: bar layout, n_samples)
#          results/01-synth/csv/rel_bars_median.csv      (make_realisation_bars.py)
#          results/01-synth/csv/rel_bars_realisations.csv
# Output : results/01-synth/figures/rel_bars_synth_<target>.{pdf,png}
#
#   TARGET=onset100 Rscript src/plotting/plot_rel_bars_synth.R     # Figure 3
#   TARGET=onset150 Rscript src/plotting/plot_rel_bars_synth.R     # Figure S4

library(ggplot2)
library(ggpattern)
library(dplyr)
library(patchwork)
library(cowplot)

# ── PROJECT ROOT ─────────────────────────────────────────────────────────────
# Resolved from this script's own location, so the script runs from any working
# directory (Rscript, source(), or line-by-line in RStudio).
ROOT <- local({
  f <- grep("^--file=", commandArgs(FALSE), value = TRUE)
  d <- if (length(f)) {
    # Rscript mangles spaces in the script path as "~+~"
    dirname(normalizePath(gsub("~\\+~", " ", sub("^--file=", "", f[1]))))
  } else if (!is.null(sys.frames()[[1]]$ofile)) {
    dirname(normalizePath(sys.frames()[[1]]$ofile))
  } else if (requireNamespace("rstudioapi", quietly = TRUE) && rstudioapi::isAvailable()) {
    dirname(normalizePath(rstudioapi::getSourceEditorContext()$path))
  } else {
    getwd()
  }
  while (!file.exists(file.path(d, "run_pipeline.m")) && dirname(d) != d) d <- dirname(d)
  if (!file.exists(file.path(d, "run_pipeline.m")))
    stop("Could not find the project root (run_pipeline.m). Set ROOT manually.")
  d
})

# ── 0. CONFIG ────────────────────────────────────────────────────────────────

selected_target <- Sys.getenv("TARGET", "onset100")  # "onset100", "onset150" or "all"


EXP <- file.path(ROOT, "results", "01-synth")
csv_path    <- file.path(EXP, "r1", "csv", "rel_bars_synth.csv")
dots_path   <- file.path(EXP, "csv", "rel_bars_realisations.csv")
recomp_path <- file.path(EXP, "csv", "rel_bars_median.csv")
out_dir  <- file.path(EXP, "figures")
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)
tagname  <- paste0("rel_bars_synth_", selected_target)
out_pdf  <- file.path(out_dir, paste0(tagname, ".pdf"))
out_png  <- file.path(out_dir, paste0(tagname, ".png"))
# Strain x-axis labels (parsed as expressions by scale_x_discrete)

strain_levels <- c("ls", "lo", "me", "hi", "hs")
strain_labels <- c(
  ls = "beta==0.8",
  lo = "beta==1",
  me = "beta==2",
  hi = "beta==3",
  hs = "beta==4"
)

bar_cap        <- 1.5
pdf_width      <- 26
pdf_height     <- if (selected_target == "all") 12 else 9
base_text_size <- 24
bar_text_size  <- 6
linewidth_leg  <- 2.2

# ── 1. LOAD & PREPARE DATA ───────────────────────────────────────────────────

df <- read.csv(csv_path, stringsAsFactors = FALSE)
df <- df %>% filter(!is.nan(rel_val) & !is.na(rel_val))

if (selected_target != "all") {
  df <- df %>% filter(target == selected_target)
}

# ── 2. COLOUR PALETTE ────────────────────────────────────────────────────────

strain_base_colors <- c(
  ls = rgb(144, 103, 167, maxColorValue = 255),
  lo = rgb(114, 147, 203, maxColorValue = 255),
  me = rgb(132, 186,  91, maxColorValue = 255),
  hi = rgb(237, 177,  32, maxColorValue = 255),
  hs = rgb(211,  94,  96, maxColorValue = 255)
)
shade_adjust <- 0.30

darken_hex <- function(hex, amount) {
  rgb_vals <- col2rgb(hex) / 255
  rgb_vals <- pmax(rgb_vals - amount, 0)
  rgb(rgb_vals[1], rgb_vals[2], rgb_vals[3])
}

# fill keyed by group_id (strain + flight combo drives the colour)
df <- df %>%
  mutate(
    base_color = strain_base_colors[strain],
    fill_color = ifelse(flights == "nf",
                        mapply(darken_hex, base_color, shade_adjust),
                        base_color)
  )

fill_map <- setNames(df$fill_color, df$group_id)
fill_map <- fill_map[!duplicated(names(fill_map))]

# ── 3. FACTOR ORDERING ───────────────────────────────────────────────────────

df$group_id <- factor(df$group_id, levels = unique(df$group_id))
df$strain   <- factor(df$strain,   levels = strain_levels)

# ── 3b. PER-REALISATION POINTS ───────────────────────────────────────────────
# The points must land on their own bar. position_dodge splits the dodge width
# by the number of groups present in that layer at each x, so the layer is
# padded with NA rows for the no-commuting groups to offer all four dodge
# slots; NA points are dropped at draw time.

# Replace each bar height with the median over its realisations, so the bar
# summarises its own dots instead of being one more draw among them.
recomp <- read.csv(recomp_path, stringsAsFactors = FALSE)
# left_join coerces the join key back to character, which would silently drop
# the group_id/strain factor levels that drive both bar order and fill colour.
# Capture and restore them.
glev <- levels(df$group_id); slev <- levels(df$strain)
df <- df %>%
  left_join(recomp %>% select(group_id, target, metric, rel_val_median,
                              n_realisations),
            by = c("group_id", "target", "metric")) %>%
  mutate(rel_val = ifelse(!is.na(rel_val_median), rel_val_median, rel_val))
df$group_id <- factor(as.character(df$group_id), levels = glev)
df$strain   <- factor(as.character(df$strain),   levels = slev)
cat("bars redrawn as median over realisations:",
    sum(!is.na(df$rel_val_median)), "\n")

dots <- read.csv(dots_path, stringsAsFactors = FALSE)
dots$realisation <- as.character(dots$realisation)
if (selected_target != "all") dots <- dots %>% filter(target == selected_target)

pad <- df %>%
  filter(commuting == "p") %>%
  distinct(group_id, strain, target, metric, flights, commuting) %>%
  mutate(realisation = NA_character_, rel_val = NA_real_)

dots <- bind_rows(dots, pad)
dots$group_id <- factor(dots$group_id, levels = levels(df$group_id))
dots$strain   <- factor(dots$strain,   levels = strain_levels)
dots <- dots %>% mutate(rel_val_plot = pmin(rel_val, bar_cap))

# Vertical extent of a panel, from the bars and the realisation points.
panel_range <- function(bar_vals, dot_vals) {
  vals <- c(bar_vals, dot_vals)
  vals <- vals[is.finite(vals)]
  plot_min <- max(0, min(vals, na.rm = TRUE) - 0.05)
  plot_max <- max(vals, na.rm = TRUE)
  span     <- max(plot_max - plot_min, 0.1)
  c(min = plot_min, max = plot_max,
    head = plot_max + span * 0.05)
}

# ── 4. DERIVED AESTHETIC COLUMNS ─────────────────────────────────────────────

df <- df %>%
  mutate(
    bar_pattern  = ifelse(commuting == "n", "stripe", "none"),
    rel_val_plot = pmin(rel_val, bar_cap),
    capped       = ifelse(rel_val > bar_cap, 1, 0)
  )

# ── 5. PANEL FACTORY ─────────────────────────────────────────────────────────
# x = strain  (group label centered naturally under dodged bars)
# dodge by group_id  (individual model bars within each strain)
# show_y       : show y-axis numbers and ticks
# show_y_label : show y-axis title
# show_title   : show metric title above panel

make_panel <- function(data_sub, target_name, metric_name,
                       show_y, show_y_label, show_title, vals_range,
                       dots_sub = NULL) {
  
  plot_min   <- vals_range[1]
  plot_max   <- vals_range[2]
  range_span <- max(plot_max - plot_min, 0.1)
  y_head     <- plot_max + range_span * 0.05  # clearance above the tallest point

  local_fill <- fill_map[levels(data_sub$group_id)]
  local_fill <- local_fill[!is.na(local_fill)]
  
  # Format metric title
  metric_title <- gsub("mean_", "Mean ", metric_name)
  metric_title <- gsub("mae", "MAE", gsub("wis", "WIS", metric_title))
  
  # Wider dodge gap (0.9) keeps bars close within a strain;
  # the natural gap between strain factor levels separates groups.
  dodge <- position_dodge(width = 0.9)
  dodge_width_val <- 0.9

  p <- ggplot(data_sub,
              aes(x       = strain,
                  y       = rel_val_plot,
                  fill    = group_id,
                  group   = group_id,
                  pattern = bar_pattern)) +
    
    geom_hline(yintercept = 1, linetype = "dotted",
               colour = "black", linewidth = 0.8) +
    
    geom_bar_pattern(
      stat            = "identity",
      position        = dodge,
      linewidth       = 0.7,
      colour          = "white",
      pattern_colour  = "gray80",
      pattern_fill    = "gray80",
      pattern_density = 0.30,
      pattern_spacing = 0.04,
      pattern_angle   = 45,
      width           = 0.85
    ) +

    geom_label(aes(y = plot_min + 0.001, label = round(n_samples)),
               position = dodge,
               vjust = 0.5, hjust = 0.5, angle = 90,
               size  = bar_text_size, color = "black",
               fill  = alpha("white", 0.5),
               linewidth = 0, label.padding = unit(0.1, "lines")) +
    
    geom_point(
      data        = filter(data_sub, capped == 1),
      aes(x = strain, y = bar_cap, group = group_id),
      inherit.aes = FALSE,
      position    = dodge,
      shape = 25, size = 2, fill = "black", colour = "black"
    ) +

    # one open point per complete realisation - the bar is their median
    { if (!is.null(dots_sub) && nrow(dots_sub))
        geom_point(
          data        = dots_sub,
          aes(x = strain, y = rel_val_plot, group = group_id),
          inherit.aes = FALSE,
          position    = dodge,
          shape = 21, size = 5.5, stroke = 1.5,
          fill = alpha("white", 0.3), colour = "gray25",
          na.rm = TRUE
        ) else NULL } +
    
    scale_fill_manual(values = local_fill, guide = "none") +
    scale_pattern_manual(values = c("stripe" = "stripe", "none" = "none"), guide = "none") +
    
    # Parsed beta expressions centered under each strain group automatically
    scale_x_discrete(labels = parse(text = strain_labels[strain_levels])) +
    
    coord_cartesian(ylim = c(plot_min, y_head)) +
    
    labs(
      x     = NULL,
      y     = if (show_y_label) sub("onset(\\d+)", "Week of onset \\1 per 100k",
                                    target_name, perl = TRUE) else NULL,
      title = if (show_title) metric_title else NULL
    ) +
    theme_bw(base_size = base_text_size) +
    theme(
      panel.border       = element_blank(),
      panel.grid.major.x = element_blank(),
      axis.ticks.x       = element_blank(),
      legend.position    = "none",
      plot.title         = element_text(size = base_text_size + 2, face = "bold", hjust = 0.5),
      axis.title.y       = element_text(size = base_text_size),
      axis.text.y        = if (show_y) element_text(size = base_text_size * 0.8, angle = 90,
                                                    vjust = 0.5, hjust = 0.5)
      else element_blank(),
      axis.ticks.y       = if (show_y) element_line() else element_blank(),
      axis.text.x        = element_text(size = base_text_size * 0.85)
    )
  p
}

# ── 6. BUILD PANEL GRID ───────────────────────────────────────────────────────
# MAE and WIS share the same y scale within each target row.
# The two onset rows (onset100, onset150) can have different scales.

targets <- unique(df$target)
metrics <- unique(df$metric)

# One y-range per target, computed across both metrics.
yr_by_target <- lapply(targets, function(t) {
  rg <- panel_range(df    %>% filter(target == t) %>% pull(rel_val_plot),
                    dots  %>% filter(target == t) %>% pull(rel_val_plot))
  c(rg[["min"]], rg[["max"]])
})
names(yr_by_target) <- targets

panels <- list()
for (ti in seq_along(targets)) {
  for (mi in seq_along(metrics)) {
    sub  <- df    %>% filter(target == targets[ti], metric == metrics[mi])
    dsub <- dots  %>% filter(target == targets[ti], metric == metrics[mi])

    panels[[length(panels) + 1]] <- make_panel(
      sub, targets[ti], metrics[mi],
      show_y       = (mi == 1),
      show_y_label = (mi == 1),
      show_title   = (ti == 1),
      vals_range   = yr_by_target[[targets[ti]]],
      dots_sub     = dsub
    )
  }
}

main_grid <- wrap_plots(panels, nrow = length(targets), ncol = length(metrics))

# ── 7. BUILD THE LEGEND ───────────────────────────────────────────────────────

dummy_df <- data.frame(
  Strain  = factor(c("ls", "lo", "me", "hi", "hs"), levels = strain_levels),
  Flights = factor(c("nf", "f",  "nf", "f",  "nf"), levels = c("nf", "f")),
  Comm    = factor(c("p",  "n",  "p",  "n",  "p"),  levels = c("p", "n"))
)

legend_plot <- ggplot(dummy_df, aes(x = Strain, y = 1)) +
  geom_bar_pattern(aes(fill    = Strain),  stat = "identity") +
  geom_bar_pattern(aes(alpha   = Flights), stat = "identity") +
  geom_bar_pattern(aes(pattern = Comm),    stat = "identity") +

  scale_fill_manual(
    name   = "Strain",
    values = strain_base_colors,
    breaks = strain_levels,
    labels = expression(beta == 0.8, beta == 1, beta == 2, beta == 3, beta == 4),
    guide  = guide_legend(order = 1,
                          override.aes = list(pattern = "none", colour = NA,
                                              linewidth = linewidth_leg))
  ) +
  scale_alpha_manual(
    name   = "Flights",
    values = c("nf" = 1, "f" = 0.99),
    labels = c("nf" = "No Flight", "f" = "Flight"),
    guide  = guide_legend(order = 2,
                          override.aes = list(fill = c("gray50", "gray80"),
                                              alpha = 1, colour = NA,
                                              pattern = "none",
                                              linewidth = linewidth_leg))
  ) +
  scale_pattern_manual(
    name   = "Commuting",
    values = c("p" = "none", "n" = "stripe"),
    labels = c("p" = "No commuting", "n" = "Commuting"),
    guide  = guide_legend(order = 3,
                          override.aes = list(fill = "gray80", colour = NA,
                                              pattern_fill    = "gray50",
                                              pattern_density = 0.3,
                                              pattern_spacing = 0.05,
                                              linewidth = 0))
  ) +
  scale_linetype_manual(values = c("solid"), guide = "none") +
  theme_void() +
  theme(
    legend.position = "right",
    legend.box      = "vertical",
    legend.title    = element_text(face = "bold", size = base_text_size * 0.9),
    legend.text     = element_text(size = base_text_size * 0.9),
    legend.key.size = unit(1.2, "cm")
  )

leg_grob <- cowplot::get_legend(legend_plot)


# ── 8. ASSEMBLE & SAVE ───────────────────────────────────────────────────────

# Lock the main_grid into a single element before attaching the legend
final_plot <- wrap_elements(full = main_grid) | leg_grob
final_plot <- final_plot + plot_layout(widths = c(10, 1))

ggsave(out_pdf, final_plot,
       width  = pdf_width,
       height = pdf_height,
       device = "pdf")
cat("Saved:", out_pdf, "\n")

ggsave(out_png, final_plot,
       width  = pdf_width,
       height = pdf_height,
       device = "png",
       dpi = 300)
cat("Saved:", out_png, "\n")