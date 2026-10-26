# install_packages.R
#
# Installs the R packages used by the figure scripts in src/plotting/ that are
# not already installed, then lists the installed version of each next to the
# version the figures were made with (R 4.6.0).
#
#   Rscript install_packages.R

tested <- c(
  ggplot2   = "4.0.3",
  ggpattern = "1.3.1",
  dplyr     = "1.2.1",
  patchwork = "1.3.2",
  cowplot   = "1.2.0",
  viridis   = "0.6.5",
  scales    = "1.4.0",
  reshape2  = "1.4.5",
  geosphere = "1.6.8",
  sf        = "1.1.0"
)

missing <- names(tested)[!vapply(names(tested), requireNamespace, logical(1),
                                 quietly = TRUE)]
if (length(missing) > 0)
  install.packages(missing, repos = "https://cloud.r-project.org")

for (p in names(tested))
  cat(sprintf("%-10s installed %-8s tested %s\n",
              p, as.character(packageVersion(p)), tested[[p]]))
