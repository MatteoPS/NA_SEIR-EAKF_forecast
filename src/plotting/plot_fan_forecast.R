# plot_fan_forecast.R
#
# Figure 5. Fan plots for the REPORTED COVID-19 data: the forecast ensemble
# (median + percentile bands) against the observed case trajectory.
#
# The grid is the manuscript layout:
#   columns = the flights x commuting factorial, in plot_rel_bars_real.R's order
#             (nf_p, f_p, nf_n, f_n)
#   rows    = the three states
# so the effect of adding flights or commuting is read ACROSS
# a row, with the state held fixed. Several leads are drawn together in each
# panel, coloured by lead.
#
# Everything is aligned on the ONSET WEEK — the first week the observed series
# reaches ONSET_THRESHOLD weekly new cases per 100,000 — which is the target the
# paper forecasts throughout (50/100k for the reported data). Forecasts are
# selected by their lead relative to that week
#   lead = forecast_week - onset_week      (negative = issued before onset)
# which is the same sign convention as the "-8 to -6 / -5 to -3 / -2 to 0"
# windows in plot_rel_bars_real.R. Each fan stops at the onset week.
#
# Units are weekly NEW cases per 100,000 — the same transform every other
# metric in the repo uses (see src/forecast/make_forecast_metrics.m).
#
# Input : results/<experiment>/csv/fan_forecast_real.csv
#         results/<experiment>/csv/fan_truth_real.csv   (both written by export_fan_data.m)
# Output: results/<experiment>/figures/fan_real_<OUT_TAG>.{pdf,png}
#
# The onset week is derived here, from the truth CSV, so changing the threshold
# needs no MATLAB re-run.
#
#   Rscript src/plotting/plot_fan_forecast.R
#   ...or just source/step through it in RStudio; everything you need to change
#   is in the CONFIG block.

library(ggplot2)
library(dplyr)
library(scales)
library(viridis)

# ── PROJECT ROOT ─────────────────────────────────────────────────────────────
# Resolved from this script's own location, so it runs from any working
# directory (Rscript, source(), or line-by-line in RStudio).
# Set ROOT_OVERRIDE to the repository path to skip the search.
ROOT_OVERRIDE <- ""

ROOT <- if (nzchar(ROOT_OVERRIDE)) ROOT_OVERRIDE else local({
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
    stop("Could not find the project root (run_pipeline.m). Set ROOT_OVERRIDE.")
  d
})

# -- EXPERIMENT SCOPE --------------------------------------------------------
# results/ holds one subtree per experiment declared in config/experiments.csv.
# Override with
#   NASEIR_EXPERIMENT=<id> Rscript <this script>
EXPERIMENT <- Sys.getenv("NASEIR_EXPERIMENT", unset = "02-real")
RESULTS    <- file.path(ROOT, "results", EXPERIMENT)
EXPERIMENTS <- read.csv(file.path(ROOT, "config", "experiments.csv"))$id
if (!(EXPERIMENT %in% EXPERIMENTS))
  stop("Unknown experiment: ", EXPERIMENT,
       "
Set NASEIR_EXPERIMENT to one of: ", paste(EXPERIMENTS, collapse = ", "))
for (d in c("csv", "figures"))
  dir.create(file.path(RESULTS, d), showWarnings = FALSE, recursive = TRUE)

# ══════════════════════════════════════════════════════════════════════════════
# 0. CONFIG — everything below this block is machinery
# ══════════════════════════════════════════════════════════════════════════════

DATASET <- "real"         # fixed: this script is the reported-data one
OUT_TAG <- "3states"      # goes into the output filename

# --- input / output paths ----------------------------------------------------
FORECAST_CSV <- file.path(RESULTS, "csv", paste0("fan_forecast_", DATASET, ".csv"))
TRUTH_CSV    <- file.path(RESULTS, "csv", paste0("fan_truth_",    DATASET, ".csv"))
OUT_PDF      <- file.path(RESULTS, "figures",
                          paste0("fan_", DATASET, "_", OUT_TAG, ".pdf"))
OUT_PNG      <- file.path(RESULTS, "figures",
                          paste0("fan_", DATASET, "_", OUT_TAG, ".png"))

# --- which states (row index into data/statecodes.csv), TOP TO BOTTOM ---------
# These become the facet ROWS, in exactly this order.
# New York is exported too ("55" = "New York (US)") but left out by default: it is
# where the real epidemic started, so its own onset gives the model almost nothing
# to assimilate first, and the full model overshoots it hardest.
STATES <- c(
  "66" = "Ontario (CA)",
  "10" = "California (US)",
  "22" = "Estado de Mexico (MX)"
)

# --- onset alignment ---------------------------------------------------------
# Onset week = first week the truth reaches this many weekly new cases per 100k.
# Computed per state.
ONSET_THRESHOLD <- 50

# Which forecasts to draw, by lead relative to that onset week.
# Several leads are drawn together in each panel and coloured by lead.
# Not every lead exists everywhere: forecasting starts at week 2, so a state whose
# onset is at week 4 has no forecast at lead -8. Missing combinations are listed
# on the console rather than silently dropped.
FORECAST_LEADS <- c(-8, -4, -2)

TRUNCATE_AT_ONSET <- TRUE   # fans stop at the onset week (the forecast target)
WEEKS_PAST_ONSET  <- 2      # ...or run this many weeks past it
SHOW_ONSET_LINE   <- TRUE   # vertical rule at the onset week, one per panel
SHOW_ONSET_LEVEL  <- TRUE   # horizontal rule at ONSET_THRESHOLD

# --- which model configurations, LEFT TO RIGHT -------------------------------
# These become the facet COLUMNS, in exactly this order — the same one
# plot_rel_bars_real.R uses for its bars (Flights: nf then f; Comm: p then n):
#   nf_p no commuting – no flight
#   f_p  no commuting – flight
#   nf_n commuting – no flight
#   f_n  commuting – flight   (the full model)
CONFIGS <- c("nf_p", "f_p", "nf_n", "f_n")
STOCH   <- "pois"    # "pois" or "det"

# --- layout ------------------------------------------------------------------
# Fixed for this figure: rows = state, columns = configuration.
COLOR_BY     <- "lead"           # "lead" | "config" | "run"
LINETYPE_BY  <- "none"           # "none" | "config" | "lead" | "run"
PANEL_SCALES <- "fixed"          # "fixed"     one y scale everywhere
                                 # "free_y"    one y scale per facet ROW (per state)
                                 # "free_each" one y scale per PANEL (needs the
                                 #             ggh4x package; falls back to free_y)
# "fixed" is the honest default here. The rows are states, whose magnitudes
# genuinely differ, so "free_y" is defensible — but the columns are the thing
# being compared, and those share a scale under either setting.

# --- band --------------------------------------------------------------------
BAND_OUTER      <- c("q05", "q95")   # 5th-95th percentile of the 150-member ensemble
BAND_INNER      <- c("q25", "q75")   # set to NULL for a single band
CENTRAL_LINE    <- "q50"             # "q50" (median) or "mean".
                                     # The ensemble is strongly right-skewed - a few
                                     # members blow up while the bulk decays - so the
                                     # mean often sits ABOVE the 95th percentile and
                                     # reads as a plotting bug. The median does not.
DROP_PRE_FORECAST <- FALSE           # TRUE = start each fan exactly at forecast_week.
                                     # FALSE keeps one observed week so the fan attaches
                                     # to the truth line. Careful: that observed week is
                                     # the 7-day smoothed series the filter assimilates,
                                     # so it sits slightly off the raw weekly truth.

# --- axes / scales -----------------------------------------------------------
X_AXIS <- "onset_rel"    # "onset_rel" weeks from onset, every panel aligned at 0
                         # "week"      absolute epidemiological week
                         # "date"      calendar date
X_LIMITS <- if (X_AXIS == "onset_rel") c(-14, 12) else NULL
CROP_DATA_TO_X <- TRUE   # TRUE  drop data outside X_LIMITS, so the y scale fits the
                         #       window (the truth's later peak stops dominating it)
                         # FALSE keep it and just zoom
Y_LOG   <- TRUE          # log10 y. Recommended: the pre-onset run-up spans orders of
                         # magnitude, and the early forecasts overshoot by ~2 more.
Y_FLOOR <- 0.5           # zeros are clamped to this before taking the log
Y_TICK_AT_ONSET <- TRUE  # add ONSET_THRESHOLD as its own y tick, so the number the
                         # horizontal rule sits at is readable off the axis. On a log
                         # scale the default breaks are decades, so 50 would not appear.
DATE_BREAKS <- "3 months"

# --- cosmetics ---------------------------------------------------------------
RIBBON_ALPHA_OUTER <- 0.20
RIBBON_ALPHA_INNER <- 0.32
LINE_WIDTH_FORECAST <- 1.0
LINE_WIDTH_TRUTH    <- 1.1
TRUTH_COLOUR        <- "black"
ONSET_LINE_COLOUR   <- "grey30"
ONSET_LINE_TYPE     <- "dashed"
ONSET_LINE_WIDTH    <- 0.7
STRIP_FILL          <- "white"   # facet strip background; "grey93" for the shaded look
BASE_TEXT_SIZE <- 20
PDF_WIDTH      <- 22     # 4 configuration columns
PDF_HEIGHT     <- NULL   # NULL = 3.6 in per facet row + 2; or set a number

# ══════════════════════════════════════════════════════════════════════════════
# 1. PALETTES  (kept in the family of src/plotting/plot_rel_bars_*.R)
# ══════════════════════════════════════════════════════════════════════════════

# plot_rel_bars_real.R uses "nf" = the same colour darkened by 0.30
shade_adjust <- 0.30
darken_hex <- function(hex, amount) {
  v <- col2rgb(hex) / 255
  v <- pmax(v - amount, 0)
  rgb(v[1], v[2], v[3])
}

LEAD_PALETTE <- "contrast"  # "contrast" a four-hue set with large separation, so
                            #            overlapping translucent fans stay legible, and
                            #            far enough from both the strain reds and the
                            #            window ambers of the other figures to not be
                            #            read against them. Similar lightness, so no
                            #            one fan visually dominates.
                            # "slate"    shades of one slate: subtle, only worth it for
                            #            many leads where hues would run out
                            # "horizon"  amber + viridis 0.60-0.92, the same colours
                            #            plot_rel_bars_real.R gives its time windows
lead_contrast <- c("#4E7A5A", "#E69F00", "#8A6BA1", "#B4442E")
lead_palette <- function(n) {
  switch(LEAD_PALETTE,
    horizon = if (n <= 1) "#E69F00"
              else c("#E69F00", viridis::viridis(n - 1, begin = 0.6, end = 0.92)),
    slate   = if (n <= 1) config_slate
              else colorRampPalette(c("#16283A", "#93B2C8"))(n),   # earliest = darkest
    if (n <= length(lead_contrast)) lead_contrast[seq_len(n)]
    else colorRampPalette(lead_contrast)(n)
  )
}

run_labels <- c(
  "601" = "commuting – no flight",
  "602" = "commuting – flight",
  "603" = "no commuting – no flight",
  "604" = "no commuting – flight"
)

# flights x commuting.
# Deliberately OUTSIDE the lead palette: leads already carry meaning here and in
# the other paper figures, and reusing those hues for the configuration would
# imply a link that does not exist. This is a single neutral slate instead.
# Order matches plot_rel_bars_real.R and is the column order of the figure.
config_levels <- c("nf_p", "f_p", "nf_n", "f_n")
config_labels <- c(
  nf_p = "no commuting – no flight",
  f_p  = "no commuting – flight",
  nf_n = "commuting – no flight",
  f_n  = "commuting – flight"
)

CONFIG_PALETTE <- "mono"   # "mono"   one slate for all four - the column strip already
                           #          names the configuration, so colour is redundant
                           #          and a flat colour reads as "same model family"
                           # "shades" four steps of that slate, for when you overlay
                           #          configurations in one panel
config_slate <- "#3C5A73"
config_colors <- if (CONFIG_PALETTE == "shades") {
  setNames(colorRampPalette(c("#22384A", "#8FAEC6"))(4), config_levels)
} else {
  setNames(rep(config_slate, 4), config_levels)
}

# ══════════════════════════════════════════════════════════════════════════════
# 2. LOAD, FIND THE ONSET, FILTER
# ══════════════════════════════════════════════════════════════════════════════

for (f in c(FORECAST_CSV, TRUTH_CSV))
  if (!file.exists(f)) stop("Missing input: ", f, "\nRun src/plotting/export_fan_data.m first.")

fc <- read.csv(FORECAST_CSV, stringsAsFactors = FALSE)
tr <- read.csv(TRUTH_CSV,    stringsAsFactors = FALSE)

fc$run_num <- sprintf("%03d", as.integer(fc$run_num))
state_rows <- as.integer(names(STATES))

fc <- fc %>% filter(loc_row %in% state_rows)
tr <- tr %>% filter(loc_row %in% state_rows)

# flights x commuting, the axis the figure contrasts
fc$config <- paste(fc$flights, fc$commuting, sep = "_")

if (!is.null(STOCH)) fc <- fc %>% filter(stoch %in% STOCH)
fc <- fc %>% filter(config %in% CONFIGS)
absent <- setdiff(CONFIGS, unique(fc$config))
if (length(absent))
  message("Not in the CSV, so not drawn: ", paste(absent, collapse = ", "),
          " — re-export with them in P.real_runs.")

# levels, hence column order, follow CONFIGS
fc$config <- factor(fc$config, levels = CONFIGS[CONFIGS %in% fc$config],
                    labels = unname(config_labels[CONFIGS[CONFIGS %in% fc$config]]))

# --- onset week per state -----------------------------------------------------
onset <- tr %>%
  group_by(truth_id, loc_row) %>%
  summarise(onset_week = if (any(truth_100k >= ONSET_THRESHOLD))
                           min(week[truth_100k >= ONSET_THRESHOLD]) else NA_integer_,
            .groups = "drop")

if (all(is.na(onset$onset_week)))
  stop("No state ever reaches ", ONSET_THRESHOLD, " per 100k — lower ONSET_THRESHOLD.")

cat(sprintf("Onset = first week the truth reaches %d per 100k\n", ONSET_THRESHOLD))
print(as.data.frame(
  onset %>%
    left_join(tr %>% distinct(truth_id, loc_row, loc_name, nick), by = c("truth_id", "loc_row")) %>%
    select(truth = nick, state = loc_name, onset_week) %>%
    arrange(truth, state)
), row.names = FALSE)

fc <- fc %>% left_join(onset, by = c("truth_id", "loc_row")) %>%
             mutate(lead = forecast_week - onset_week)
tr <- tr %>% left_join(onset, by = c("truth_id", "loc_row"))

# --- keep only the requested leads -------------------------------------------
asked <- fc %>% distinct(nickname, truth_id, loc_row, loc_name, onset_week)
asked <- do.call(rbind, lapply(FORECAST_LEADS, function(L) { asked$lead <- L; asked }))

fc <- fc %>% filter(!is.na(lead), lead %in% FORECAST_LEADS)

missing <- asked %>%
  anti_join(fc %>% distinct(nickname, loc_row, lead), by = c("nickname", "loc_row", "lead"))
if (nrow(missing)) {
  cat("\nNo forecast at these lead / state combinations",
      "(forecasting starts at week 2, so leads earlier than 2 - onset_week do not exist):\n")
  print(as.data.frame(missing %>% select(run = nickname, state = loc_name, onset_week, lead) %>%
                        arrange(run, state, lead)), row.names = FALSE)
}

if (!nrow(fc)) stop("No forecast rows left — check FORECAST_LEADS / ONSET_THRESHOLD / CONFIGS.")

# --- trim each fan at the onset week -----------------------------------------
if (TRUNCATE_AT_ONSET) fc <- fc %>% filter(week <= onset_week + WEEKS_PAST_ONSET)
if (DROP_PRE_FORECAST) fc <- fc %>% filter(is_forecast == 1)

# --- state panels, in the order given by STATES (these are the ROWS) ----------
state_lab <- function(d) factor(STATES[as.character(d$loc_row)], levels = unname(STATES))
fc$state <- state_lab(fc)
tr$state <- state_lab(tr)

# --- x variable ---------------------------------------------------------------
# export_fan_data.m writes ISO dates; older exports used MATLAB's dd-MMM-yyyy.
parse_week_date <- function(v) {
  v <- ifelse(v %in% c("", "NaT", "NA"), NA_character_, as.character(v))
  d <- tryCatch(as.Date(v), error = function(e) rep(as.Date(NA), length(v)))
  if (all(is.na(d)) && any(!is.na(v)))
    d <- suppressWarnings(as.Date(v, format = "%d-%b-%Y"))
  d
}

if (X_AXIS == "date") {
  fc$x <- parse_week_date(fc$week_date)
  tr$x <- parse_week_date(tr$week_date)
} else if (X_AXIS == "onset_rel") {
  fc$x <- fc$week - fc$onset_week
  tr$x <- tr$week - tr$onset_week
} else {
  fc$x <- fc$week
  tr$x <- tr$week
}
tr <- tr %>% filter(!is.na(x))

# Cropping (rather than zooming) lets the y scale fit the plotted window.
if (!is.null(X_LIMITS) && CROP_DATA_TO_X) {
  pad <- if (inherits(fc$x, "Date")) 7 else 1
  lo  <- X_LIMITS[1] - pad
  hi  <- X_LIMITS[2] + pad
  fc  <- fc %>% filter(x >= lo, x <= hi)
  tr  <- tr %>% filter(x >= lo, x <= hi)
}

# one drawn fan = one run x one lead x one state
fc$fan_id <- paste(fc$run_num, fc$forecast_week, fc$loc_row, sep = "|")

# ══════════════════════════════════════════════════════════════════════════════
# 3. AESTHETIC KEYS
# ══════════════════════════════════════════════════════════════════════════════

col_of <- function(key) switch(key, run = "run_num", key)
key_title <- function(key) switch(key,
  run = "Model run", config = "Model", lead = "Weeks from onset", key)

lead_lab <- function(v) sprintf("%+d", v)

# --- colour ------------------------------------------------------------------
if (COLOR_BY == "lead") {
  lv <- sort(unique(fc$lead))
  fc$col_key <- factor(fc$lead, levels = lv)
  col_values <- setNames(lead_palette(length(lv)), lv)
  col_labels <- setNames(lead_lab(lv), lv)
  col_title  <- "Weeks from onset"

} else if (COLOR_BY == "config") {
  # fc$config is already the labelled factor, in CONFIGS order
  lv <- levels(droplevels(fc$config))
  fc$col_key <- factor(fc$config, levels = lv)
  keys <- CONFIGS[CONFIGS %in% names(config_labels)][match(lv, unname(config_labels[CONFIGS]))]
  col_values <- setNames(unname(config_colors[keys]), lv)
  col_labels <- setNames(lv, lv)
  col_title  <- "Model"

} else if (COLOR_BY == "run") {
  lv <- sort(unique(fc$run_num))
  base <- lead_palette(length(lv))
  # keep the plot_rel_bars convention: "no flights" is the darker shade
  fl <- fc$flights[match(lv, fc$run_num)]
  col_values <- setNames(ifelse(fl == "nf", mapply(darken_hex, base, shade_adjust), base), lv)
  fc$col_key <- factor(fc$run_num, levels = lv)
  col_labels <- setNames(ifelse(lv %in% names(run_labels),
                                paste0(lv, ": ", run_labels[lv]), lv), lv)
  col_title <- "Model run"

} else stop("COLOR_BY must be one of: lead, config, run")

# --- linetype ----------------------------------------------------------------
lt_values <- NULL
if (LINETYPE_BY != "none") {
  lt_col <- col_of(LINETYPE_BY)
  lt_lv  <- sort(unique(fc[[lt_col]]))
  fc$lt_key  <- factor(fc[[lt_col]], levels = lt_lv)
  lt_values  <- setNames(rep(c("solid", "22", "42", "1343"), length.out = length(lt_lv)), lt_lv)
  lt_labels  <- switch(LINETYPE_BY,
                       lead   = lead_lab(lt_lv),
                       config = as.character(lt_lv),
                       as.character(lt_lv))
  lt_title   <- key_title(LINETYPE_BY)
} else {
  fc$lt_key <- factor("a")
}

# --- the truth has to be repeated across the configuration columns ------------
# It depends on the state only, so without this it would be drawn in one column.
config_lv <- levels(droplevels(fc$config))
tr <- do.call(rbind, lapply(config_lv, function(l) {
  tr$config <- factor(l, levels = config_lv); tr
}))

# --- onset rules, one per panel ----------------------------------------------
# Taken from the truth, so it lands on the right x whatever X_AXIS is.
onset_lines <- tr %>%
  filter(week == onset_week) %>%
  distinct(state, config, x)

# ══════════════════════════════════════════════════════════════════════════════
# 4. BUILD THE PLOT
# ══════════════════════════════════════════════════════════════════════════════

y_of <- function(v) if (Y_LOG) pmax(v, Y_FLOOR) else v

p <- ggplot()

# --- onset rules (behind everything) -----------------------------------------
if (SHOW_ONSET_LINE && nrow(onset_lines)) {
  p <- p + geom_vline(data = onset_lines, aes(xintercept = x),
                      colour = ONSET_LINE_COLOUR, linetype = ONSET_LINE_TYPE,
                      linewidth = ONSET_LINE_WIDTH)
}
if (SHOW_ONSET_LEVEL) {
  p <- p + geom_hline(yintercept = ONSET_THRESHOLD,
                      colour = ONSET_LINE_COLOUR, linetype = ONSET_LINE_TYPE,
                      linewidth = ONSET_LINE_WIDTH)
}

# --- outer band ---------------------------------------------------------------
p <- p + geom_ribbon(
  data = fc,
  aes(x = x, ymin = y_of(.data[[BAND_OUTER[1]]]), ymax = y_of(.data[[BAND_OUTER[2]]]),
      group = fan_id, fill = col_key),
  alpha = RIBBON_ALPHA_OUTER, colour = NA
)

# --- inner band ---------------------------------------------------------------
if (!is.null(BAND_INNER)) {
  p <- p + geom_ribbon(
    data = fc,
    aes(x = x, ymin = y_of(.data[[BAND_INNER[1]]]), ymax = y_of(.data[[BAND_INNER[2]]]),
        group = fan_id, fill = col_key),
    alpha = RIBBON_ALPHA_INNER, colour = NA
  )
}

# --- ensemble central line ----------------------------------------------------
p <- p + geom_line(
  data = fc,
  aes(x = x, y = y_of(.data[[CENTRAL_LINE]]), group = fan_id,
      colour = col_key, linetype = lt_key),
  linewidth = LINE_WIDTH_FORECAST
)

# --- truth (drawn last so it stays visible on top of the fans) ----------------
p <- p + geom_line(data = tr,
                   aes(x = x, y = y_of(truth_100k),
                       group = interaction(config, loc_row, truth_id)),
                   colour = TRUTH_COLOUR,
                   linewidth = LINE_WIDTH_TRUTH)

# --- scales -------------------------------------------------------------------
# A monochrome configuration legend would be four identical swatches, and the
# column strips already name them, so drop it.
colour_legend <- !(COLOR_BY == "config" && CONFIG_PALETTE == "mono")

p <- p +
  scale_colour_manual(name = col_title, values = col_values, labels = col_labels,
                      guide = if (colour_legend) "legend" else "none") +
  scale_fill_manual(  name = col_title, values = col_values, labels = col_labels,
                      guide = if (colour_legend) "legend" else "none")

if (LINETYPE_BY != "none") {
  p <- p + scale_linetype_manual(name = lt_title, values = lt_values, labels = lt_labels)
} else {
  p <- p + scale_linetype_manual(values = c(a = "solid"), guide = "none")
}

# The onset level gets its own tick: on a log scale the default breaks are
# decades, so the number the dashed rule sits at would otherwise be unreadable.
y_fmt <- label_number(accuracy = 1, big.mark = ",")
if (Y_LOG) {
  y_breaks <- if (Y_TICK_AT_ONSET) {
    function(lims) sort(unique(c(log_breaks()(lims), ONSET_THRESHOLD)))
  } else waiver()
  p <- p + scale_y_log10(breaks = y_breaks, labels = y_fmt)
} else {
  y_breaks <- if (Y_TICK_AT_ONSET) {
    function(lims) sort(unique(c(pretty_breaks(6)(lims), ONSET_THRESHOLD)))
  } else waiver()
  p <- p + scale_y_continuous(breaks = y_breaks, labels = y_fmt)
}

if (X_AXIS == "date") {
  p <- p + scale_x_date(date_breaks = DATE_BREAKS, date_labels = "%b %Y")
} else if (X_AXIS == "onset_rel") {
  p <- p + scale_x_continuous(breaks = pretty_breaks(6))
}

if (!is.null(X_LIMITS)) p <- p + coord_cartesian(xlim = X_LIMITS)

# rows = state, columns = configuration.
# facet_grid can only free y per row; ggh4x can free it per panel.
facet_f <- state ~ config
if (PANEL_SCALES == "free_each" && requireNamespace("ggh4x", quietly = TRUE)) {
  p <- p + ggh4x::facet_grid2(facet_f, scales = "free_y", independent = "y")
} else {
  if (PANEL_SCALES == "free_each")
    message('PANEL_SCALES = "free_each" needs the ggh4x package; falling back to "free_y".')
  p <- p + facet_grid(facet_f,
                      scales = if (PANEL_SCALES == "fixed") "fixed" else "free_y")
}

x_title <- switch(X_AXIS, onset_rel = "Weeks from onset", week = "Week", date = NULL)
y_title <- sprintf("Weekly new cases per 100,000   (onset = %d)", ONSET_THRESHOLD)

p <- p +
  labs(x = x_title, y = y_title) +
  theme_bw(base_size = BASE_TEXT_SIZE) +
  theme(
    panel.border       = element_rect(colour = "grey70", fill = NA),
    panel.grid.minor   = element_blank(),
    strip.background   = element_rect(fill = STRIP_FILL, colour = NA),
    strip.text         = element_text(face = "bold", size = BASE_TEXT_SIZE),
    strip.text.y       = element_text(angle = -90),
    legend.position    = "right",
    legend.box         = "vertical",
    legend.title       = element_text(face = "bold", size = BASE_TEXT_SIZE * 0.9),
    legend.text        = element_text(size = BASE_TEXT_SIZE * 0.9),
    legend.key.width   = unit(1.6, "cm"),
    axis.text          = element_text(size = BASE_TEXT_SIZE),
    axis.text.x        = if (X_AXIS == "date")
      element_text(size = BASE_TEXT_SIZE * 0.75, angle = 45, hjust = 1)
      else element_text(size = BASE_TEXT_SIZE * 0.75)
  ) +
  guides(
    fill   = if (colour_legend) guide_legend(order = 1,
                                             override.aes = list(alpha = 0.5, colour = NA)) else "none",
    colour = if (colour_legend) guide_legend(order = 1,
                                             override.aes = list(linewidth = 2)) else "none"
  )

# ══════════════════════════════════════════════════════════════════════════════
# 5. SAVE
# ══════════════════════════════════════════════════════════════════════════════

dir.create(dirname(OUT_PDF), showWarnings = FALSE, recursive = TRUE)

n_rows <- nlevels(droplevels(fc$state))
fig_h  <- if (is.null(PDF_HEIGHT)) 3.6 * max(n_rows, 1) + 2 else PDF_HEIGHT

ggsave(OUT_PDF, p, width = PDF_WIDTH, height = fig_h, device = "pdf",
       encoding = "WinAnsi", limitsize = FALSE)   # WinAnsi (CP1252) has the en dash
cat("Saved:", OUT_PDF, "\n")

ggsave(OUT_PNG, p, width = PDF_WIDTH, height = fig_h, device = "png", dpi = 200,
       limitsize = FALSE)
cat("Saved:", OUT_PNG, "\n")
