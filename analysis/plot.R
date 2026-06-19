## Urban5 — analysis and replication of the GUI plots
##
## Usage:
##   Rscript analysis/plot.R runs/metrics_*.csv runs/state_*.csv
##
## Or interactively: source("analysis/plot.R") after setting paths below.
##
## Produces one PDF per run tag in analysis/output/.

suppressPackageStartupMessages({
  library(ggplot2)
  library(dplyr)
  library(tidyr)
  library(patchwork)
  library(scales)
})

# ── helpers ───────────────────────────────────────────────────────────────────

tag_from_path <- function(path) {
  sub("^.*/(?:metrics|state)_(.+)\\.csv$", "\\1", path)
}

# read all metrics files passed as arguments (or from default glob)
args <- commandArgs(trailingOnly = TRUE)
metrics_files <- args[grepl("metrics_", args)]
state_files   <- args[grepl("state_",   args)]

if (length(metrics_files) == 0) {
  metrics_files <- Sys.glob("runs/metrics_*.csv")
  state_files   <- Sys.glob("runs/state_*.csv")
}

if (length(metrics_files) == 0) stop("No metrics CSVs found. Run src/run_headless.jl first.")

dir.create("analysis/output", showWarnings = FALSE, recursive = TRUE)

theme_urban <- function() {
  theme_minimal(base_size = 11) +
    theme(
      panel.background = element_rect(fill = "#111111", color = NA),
      plot.background  = element_rect(fill = "#1a1a1a", color = NA),
      panel.grid       = element_line(color = "#2a2a2a"),
      text             = element_text(color = "#cccccc"),
      axis.text        = element_text(color = "#888888"),
      strip.text       = element_text(color = "#aaaaaa"),
      plot.title       = element_text(color = "#dddddd", size = 12),
      plot.subtitle    = element_text(color = "#888888", size = 9),
      legend.background = element_rect(fill = "#1a1a1a"),
    )
}

# ── per-run plots ─────────────────────────────────────────────────────────────

for (mf in metrics_files) {
  tag   <- tag_from_path(mf)
  sf    <- file.path(dirname(mf), paste0("state_", tag, ".csv"))

  met <- read.csv(mf)
  cat("Processing:", tag, " ticks:", nrow(met), "\n")

  # ── 1. Time series panel (mirrors GUI charts) ──────────────────────────────

  p_moves <- ggplot(met, aes(tick, moves_this_sweep)) +
    geom_line(color = "#44aaff", linewidth = 0.7) +
    labs(title = "Moves per sweep", x = NULL, y = "moves") +
    theme_urban()

  p_corr <- ggplot(met, aes(tick, income_height_corr)) +
    geom_line(color = "#ffaa44", linewidth = 0.7) +
    geom_hline(yintercept = 0, color = "#444", linetype = "dashed") +
    coord_cartesian(ylim = c(-1, 1)) +
    labs(title = "Income–height correlation", x = NULL, y = "ρ") +
    theme_urban()

  p_inv <- ggplot(met, aes(tick, inversions)) +
    geom_line(color = "#ff6644", linewidth = 0.7) +
    labs(title = "Inversions", x = "tick", y = "count") +
    theme_urban()

  p_ts <- p_moves / p_corr / p_inv +
    plot_annotation(title = paste("Time series —", tag))

  ggsave(file.path("analysis/output", paste0("timeseries_", tag, ".pdf")),
         p_ts, width = 8, height = 7, bg = "#1a1a1a")

  # ── 2. Spatial heatmap + bid-rent profile (requires state CSV) ────────────

  if (!file.exists(sf)) {
    cat("  No state file for", tag, "— skipping spatial plots\n")
    next
  }

  st <- read.csv(sf)
  st$is_hub <- as.logical(st$is_hub)

  # column aggregates
  col_agg <- st %>%
    group_by(x, y) %>%
    summarise(
      height  = max(floor) + 1L,
      density = n(),
      max_inc = max(income),
      .groups = "drop"
    )

  # spatial heatmap (height)
  p_hmap <- ggplot(col_agg, aes(x, y, fill = height)) +
    geom_tile() +
    scale_fill_viridis_c(option = "viridis", name = "height") +
    coord_fixed() +
    labs(title = "Column height (spatial)", x = "x", y = "y") +
    theme_urban() +
    theme(legend.position = "right")

  # hub marker if present
  if (any(st$is_hub)) {
    hub_pos <- st %>% filter(is_hub) %>% select(x, y)
    p_hmap <- p_hmap +
      geom_point(data = hub_pos, aes(x, y), color = "yellow",
                 shape = 5, size = 3, stroke = 1.5, inherit.aes = FALSE)
  }

  # bid-rent: find top peak (column with max height)
  peak <- col_agg[which.max(col_agg$height), ]

  col_agg <- col_agg %>%
    mutate(dist = sqrt((x - peak$x)^2 + (y - peak$y)^2))

  # bin by integer distance, compute mean height
  br_bins <- col_agg %>%
    mutate(dist_bin = floor(dist) + 0.5) %>%
    group_by(dist_bin) %>%
    summarise(mean_h = mean(height), .groups = "drop")

  n_peaks <- {
    # rough local-max count (height >= all 8 neighbors)
    col_mat <- col_agg
    is_local_max <- sapply(seq_len(nrow(col_mat)), function(i) {
      xi <- col_mat$x[i]; yi <- col_mat$y[i]; hi <- col_mat$height[i]
      nbrs <- col_agg %>% filter(abs(x - xi) <= 1, abs(y - yi) <= 1,
                                  !(x == xi & y == yi))
      nrow(nbrs) == 0 || all(hi >= nbrs$height)
    })
    sum(is_local_max)
  }

  p_bidr <- ggplot(col_agg, aes(dist, height)) +
    geom_point(color = "#4499ff", alpha = 0.4, size = 1.5) +
    geom_line(data = br_bins, aes(dist_bin, mean_h),
              color = "#ffee44", linewidth = 1.2, inherit.aes = FALSE) +
    labs(
      title    = paste0("Bid-rent profile  (", n_peaks, " center",
                        ifelse(n_peaks != 1, "s", ""), ")"),
      subtitle = paste0("Peak at (", peak$x, ",", peak$y,
                        ")  h=", peak$height),
      x = "distance from tallest column",
      y = "column height"
    ) +
    theme_urban()

  p_spatial <- p_hmap + p_bidr +
    plot_annotation(title = paste("Spatial structure —", tag))

  ggsave(file.path("analysis/output", paste0("spatial_", tag, ".pdf")),
         p_spatial, width = 12, height = 5, bg = "#1a1a1a")

  cat("  Saved: timeseries_", tag, ".pdf  spatial_", tag, ".pdf\n", sep = "")
}

# ── multi-run comparison (if >1 run) ─────────────────────────────────────────

if (length(metrics_files) > 1) {
  all_met <- bind_rows(lapply(metrics_files, function(f) {
    read.csv(f) %>% mutate(run = tag_from_path(f))
  }))

  p_comp_moves <- ggplot(all_met, aes(tick, moves_this_sweep, color = run)) +
    geom_line(linewidth = 0.6, alpha = 0.8) +
    labs(title = "Moves per sweep — all runs", x = "tick", y = "moves",
         color = NULL) +
    theme_urban() + theme(legend.position = "bottom")

  p_comp_corr <- ggplot(all_met, aes(tick, income_height_corr, color = run)) +
    geom_line(linewidth = 0.6, alpha = 0.8) +
    coord_cartesian(ylim = c(-1, 1)) +
    labs(title = "Income–height correlation — all runs", x = "tick", y = "ρ",
         color = NULL) +
    theme_urban() + theme(legend.position = "bottom")

  p_comp <- p_comp_moves / p_comp_corr +
    plot_annotation(title = "Multi-run comparison")

  ggsave("analysis/output/comparison.pdf", p_comp, width = 9, height = 7,
         bg = "#1a1a1a")
  cat("Saved: comparison.pdf\n")
}

cat("Done. Plots in analysis/output/\n")
