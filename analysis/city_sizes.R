## City size distribution analysis
##
## Usage:
##   Rscript analysis/city_sizes.R [large_outdir]
##
## Reads city_sizes_*.csv and colheight_tick*.csv from outdir.
## Produces analysis/output/city_sizes.pdf

suppressPackageStartupMessages({
  library(ggplot2)
  library(dplyr)
  library(scales)
})

args    <- commandArgs(trailingOnly = TRUE)
outdir  <- if (length(args) >= 1) args[1] else "runs/large"

dir.create("analysis/output", showWarnings = FALSE, recursive = TRUE)
out_pdf <- "analysis/output/city_sizes.pdf"

# ── load data ────────────────────────────────────────────────────────────────

city_files <- list.files(outdir, "city_sizes.*\\.csv", full.names = TRUE)
if (length(city_files) == 0) stop("No city_sizes*.csv found in ", outdir)

cities <- read.csv(city_files[1])
cat("Loaded", nrow(cities), "cities from", city_files[1], "\n")
cat("Total agents housed:", sum(cities$population), "\n")
cat("Population range:", min(cities$population), "–", max(cities$population), "\n")

# rank-size: sort descending by population
cities <- cities[order(-cities$population), ]
cities$rank <- seq_len(nrow(cities))

# drop empty cities (area=0 or population=0 shouldn't happen but guard anyway)
cities <- cities[cities$population > 0, ]

# ── colheight snapshots ───────────────────────────────────────────────────────

snap_files <- sort(list.files(outdir, "colheight_tick.*\\.csv", full.names = TRUE))

# ── theme ─────────────────────────────────────────────────────────────────────

th <- theme_minimal(base_size = 11) +
  theme(
    panel.background  = element_rect(fill = "#111", color = NA),
    plot.background   = element_rect(fill = "#1a1a1a", color = NA),
    panel.grid        = element_line(color = "#2a2a2a"),
    text              = element_text(color = "#ccc"),
    axis.text         = element_text(color = "#888"),
    strip.text        = element_text(color = "#aaa"),
    legend.background = element_rect(fill = "#1a1a1a"),
    plot.title        = element_text(color = "#ddd", size = 13, face = "bold"),
    plot.subtitle     = element_text(color = "#888", size = 9),
  )

# ── open PDF ─────────────────────────────────────────────────────────────────

pdf(out_pdf, width = 12, height = 7, bg = "#1a1a1a")

# ── page 1: rank-size plot (log-log) — Zipf's law check ─────────────────────

p_ranksize <- ggplot(cities, aes(x = rank, y = population)) +
  geom_point(color = "#4499ff", alpha = 0.4, size = 1.2) +
  geom_smooth(method = "lm", color = "#ffee44", linewidth = 1, se = FALSE,
              formula = y ~ x) +
  scale_x_log10(labels = comma) +
  scale_y_log10(labels = comma) +
  labs(
    title    = "Rank-size plot (log-log)  — Zipf test",
    subtitle = "Linear fit in log-log = power law (Zipf). Concave = log-normal. Convex = exponential.",
    x        = "Rank (1 = largest)",
    y        = "Population"
  ) +
  th
print(p_ranksize)

# ── page 2: log-rank vs population — exponential test ───────────────────────
# Exponential: log(rank) = a + b * population → linear in (pop, log rank)

p_exp <- ggplot(cities, aes(x = population, y = rank)) +
  geom_point(color = "#4499ff", alpha = 0.4, size = 1.2) +
  geom_smooth(method = "lm", color = "#ff8844", linewidth = 1, se = FALSE,
              formula = y ~ x) +
  scale_y_log10(labels = comma) +
  labs(
    title    = "Rank vs population  (log rank, linear pop)  — exponential test",
    subtitle = "Linear fit here = exponential distribution. Compare R2 with log-log plot above.",
    x        = "Population",
    y        = "Rank (log scale)"
  ) +
  th
print(p_exp)

# ── page 3: population histogram ─────────────────────────────────────────────

p_hist <- ggplot(cities, aes(x = population)) +
  geom_histogram(fill = "#4499ff", color = "#111", bins = 60, alpha = 0.85) +
  scale_x_log10(labels = comma) +
  labs(
    title    = "City population distribution (log-scale x)",
    subtitle = paste0(nrow(cities), " cities detected (8-connected occupied-column clusters)"),
    x        = "Population (log scale)",
    y        = "Count"
  ) +
  th
print(p_hist)

# ── page 4: population vs area scatter ───────────────────────────────────────

p_pop_area <- ggplot(cities, aes(x = area, y = population, color = max_height)) +
  geom_point(alpha = 0.6, size = 1.5) +
  scale_x_log10(labels = comma) +
  scale_y_log10(labels = comma) +
  scale_color_gradient(low = "#1a4a1a", high = "#ffee44", name = "max\nheight") +
  labs(
    title    = "City population vs area (columns)",
    subtitle = "Color = maximum tower height. Tall cities are denser.",
    x        = "Area (occupied columns, log scale)",
    y        = "Population (log scale)"
  ) +
  th
print(p_pop_area)

# ── page 5: income vs population ─────────────────────────────────────────────

p_inc <- ggplot(cities, aes(x = rank, y = mean_income)) +
  geom_point(color = "#ff8844", alpha = 0.5, size = 1.2) +
  geom_smooth(method = "loess", color = "#ffee44", linewidth = 1, se = FALSE,
              span = 0.4, formula = y ~ x) +
  scale_x_log10(labels = comma) +
  labs(
    title    = "Mean income by city rank",
    subtitle = "If the monocentricity mechanism works: largest city should have highest income.",
    x        = "Rank (log scale)",
    y        = "Mean income"
  ) +
  th
print(p_inc)

# ── page 6: colheight snapshots over time (top-10 columns) ───────────────────

if (length(snap_files) >= 2) {
  snap_list <- lapply(snap_files, function(f) {
    tick_val <- as.integer(gsub(".*tick([0-9]+)\\.csv", "\\1", basename(f)))
    d <- read.csv(f)
    d$tick <- tick_val
    d
  })
  snaps <- bind_rows(snap_list)
  snaps <- snaps[order(-snaps$height), ]
  # for each tick, keep the top 20 columns (by height)
  snaps <- snaps %>% group_by(tick) %>% slice_max(height, n = 20) %>% ungroup()
  snaps$col_id <- paste0(snaps$x, "_", snaps$y)

  p_snap <- ggplot(snaps, aes(x = tick, y = height, group = col_id, color = height)) +
    geom_line(alpha = 0.5, linewidth = 0.8) +
    scale_color_gradient(low = "#1a4a1a", high = "#ffee44", name = "height") +
    labs(
      title    = "Top-20 column heights over time",
      subtitle = "Each line is one (x,y) column. Rising lines = agglomeration. Plateau = convergence.",
      x        = "Tick",
      y        = "Column height (agents)"
    ) +
    th
  print(p_snap)
}

# ── page 7: power-law vs exponential: simple fit summary ─────────────────────

lm_powerlaw <- tryCatch(
  lm(log(population) ~ log(rank), data = cities),
  error = function(e) NULL
)
lm_exp <- tryCatch(
  lm(log(rank) ~ population, data = cities),
  error = function(e) NULL
)

r2_pl  <- if (!is.null(lm_powerlaw)) summary(lm_powerlaw)$r.squared else NA
r2_exp <- if (!is.null(lm_exp))      summary(lm_exp)$r.squared      else NA
slope_pl  <- if (!is.null(lm_powerlaw)) coef(lm_powerlaw)[["log(rank)"]]  else NA
slope_exp <- if (!is.null(lm_exp))      coef(lm_exp)[["population"]]      else NA

cat("\nModel fit summary:\n")
cat(sprintf("  Power law  (log pop ~ log rank):  R2=%.3f  slope=%.3f\n", r2_pl,  slope_pl))
cat(sprintf("  Exponential (log rank ~ pop):     R2=%.3f  decay=%.4f\n", r2_exp, slope_exp))

label <- paste0(
  "Power law:   R2 = ", round(r2_pl,  3), "   slope = ", round(slope_pl,  3), "\n",
  "Exponential: R2 = ", round(r2_exp, 3), "   decay = ", round(slope_exp, 4), "\n\n",
  "n cities: ", nrow(cities), "\n",
  "Zipf (Pareto) exponent = ", round(-1/slope_pl, 3), "  (pure Zipf = 1)\n",
  "Exponential mean city = ", round(-1/slope_exp, 1), " agents"
)

p_fit <- ggplot() +
  annotate("text", x = 0.05, y = 0.9, hjust = 0, vjust = 1,
           label    = label,
           color    = "#ccc",
           size     = 4.5,
           family   = "mono") +
  annotate("text", x = 0.05, y = 0.25, hjust = 0, vjust = 1,
           label    = paste0(
             "Interpretation:\n",
             "  R2(power law) >> R2(exp)  →  Zipf-like (real cities)\n",
             "  R2(exp) >> R2(power law)  →  exponential (many models)\n",
             "  Both low  →  neither fits; lognormal or mixed"
           ),
           color    = "#888",
           size     = 3.8,
           family   = "mono") +
  xlim(0, 1) + ylim(0, 1) +
  labs(title = "Distribution fit summary") +
  th + theme(axis.text = element_blank(), axis.title = element_blank(),
             panel.grid = element_blank())
print(p_fit)

dev.off()
cat("\nReport written to:", out_pdf, "\n")
