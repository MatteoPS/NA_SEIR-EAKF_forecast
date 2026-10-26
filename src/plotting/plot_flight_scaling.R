# plot_flight_scaling.R
#
# Figure S6: the daily multiplier applied to the air passenger travel matrix P
# over the real-incidence window (20 Jan 2020 - 31 Mar 2021).
#
# Input : results/00-network/csv/flight_scaling.csv  (export_flight_scaling.m)
# Output: results/00-network/figures/flight_scaling.{pdf,png}
#
#   Rscript src/plotting/plot_flight_scaling.R

library(ggplot2)

# -- PROJECT ROOT ------------------------------------------------------------
# Resolved from this script's own location, so it runs from any working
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

# -- EXPERIMENT SCOPE --------------------------------------------------------
# The multipliers are inputs, not the output of a run, so they live with the
# other input figures. Override with NASEIR_EXPERIMENT=<id>.
EXPERIMENT <- Sys.getenv("NASEIR_EXPERIMENT", unset = "00-network")
RESULTS    <- file.path(ROOT, "results", EXPERIMENT)
csv_path   <- file.path(RESULTS, "csv", "flight_scaling.csv")
if (!file.exists(csv_path))
  stop("Missing ", csv_path, "\nRun export_flight_scaling.m first.")

dir.create(file.path(RESULTS, "figures"), showWarnings = FALSE, recursive = TRUE)

# -- DATA --------------------------------------------------------------------
df <- read.csv(csv_path, stringsAsFactors = FALSE)
df$date <- as.Date(df$date)

base_text_size <- 11

cols <- c(Uncorrected   = "grey55",
          Domestic      = "#1f6feb",
          International = "#c9450e",
          Composite     = "#111111")
ltys <- c(Uncorrected = "dashed", Domestic = "solid",
          International = "solid", Composite = "solid")
lwds <- c(Uncorrected = 0.7, Domestic = 0.7, International = 0.7, Composite = 1.4)

# The 2016 baseline, the two US series the weighted average is built from, and
# the weighted average itself.
s1_labels <- c(Uncorrected   = "2016 volumes",
               Domestic      = "US domestic",
               International = "US international",
               Composite     = "Weighted average")
s1 <- df[df$label %in% names(s1_labels), ]
# Weighted average last so it draws on top.
s1$label <- factor(s1_labels[as.character(s1$label)],
                   levels = s1_labels[c("Uncorrected", "Domestic", "International", "Composite")])
s1_order <- c("Weighted average", "US domestic", "US international", "2016 volumes")

s1_cols <- setNames(cols[c("Uncorrected", "Domestic", "International", "Composite")], s1_labels)
s1_ltys <- setNames(ltys[c("Uncorrected", "Domestic", "International", "Composite")], s1_labels)
s1_lwds <- setNames(lwds[c("Uncorrected", "Domestic", "International", "Composite")], s1_labels)

p_s1 <- ggplot(s1, aes(date, s, colour = label, linetype = label, linewidth = label)) +
  geom_line() +
  scale_colour_manual(values = s1_cols, breaks = s1_order, name = NULL) +
  scale_linetype_manual(values = s1_ltys, breaks = s1_order, name = NULL) +
  scale_linewidth_manual(values = s1_lwds, breaks = s1_order, name = NULL) +
  scale_x_date(breaks = seq(as.Date("2020-02-01"), as.Date("2021-04-01"),
                            by = "2 months"),
               date_labels = "%b\n%Y",
               expand = expansion(mult = c(0.01, 0.01))) +
  scale_y_continuous(limits = c(0, 1.25),
                     breaks = seq(0, 1.2, 0.2),
                     expand = expansion(mult = c(0, 0.02))) +
  labs(x = NULL,
       y = "Multiplier on daily air travel\n(1.0 = 2016 volumes)") +
  theme_bw(base_size = base_text_size) +
  theme(
    panel.grid.minor = element_blank(),
    legend.position  = "right",
    legend.key.width = unit(1.4, "lines"),
    axis.title.y     = element_text(size = base_text_size),
    axis.text        = element_text(size = base_text_size * 0.85)
  )

out_s1_pdf <- file.path(RESULTS, "figures", "flight_scaling.pdf")
out_s1_png <- file.path(RESULTS, "figures", "flight_scaling.png")
ggsave(out_s1_pdf, p_s1, width = 9, height = 4, units = "in")
ggsave(out_s1_png, p_s1, width = 9, height = 4, units = "in", dpi = 300)
cat("Wrote:\n  ", out_s1_pdf, "\n  ", out_s1_png, "\n", sep = "")
