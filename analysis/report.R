## Urban5 parameter sweep report
##
## Usage:
##   Rscript analysis/report.R runs/sweep_summary.csv runs/
##
## Produces: analysis/output/sweep_report.pdf

suppressPackageStartupMessages({
  library(ggplot2)
  library(dplyr)
  library(tidyr)
  library(patchwork)
  library(scales)
  library(forcats)
})

args      <- commandArgs(trailingOnly = TRUE)
sum_path  <- if (length(args) >= 1) args[1] else "runs/sweep_summary.csv"
runs_dir  <- if (length(args) >= 2) args[2] else "runs"

if (!file.exists(sum_path)) stop("Summary CSV not found: ", sum_path)

dir.create("analysis/output", showWarnings = FALSE, recursive = TRUE)
out_pdf <- "analysis/output/sweep_report.pdf"

d <- read.csv(sum_path, stringsAsFactors = FALSE)
d$converged   <- as.logical(d$converged)
cat("Loaded", nrow(d), "rows from", sum_path, "\n")

# ── factor ordering ───────────────────────────────────────────────────────────

d$p_tri_lab  <- factor(paste0("p_tri=", d$p_tri),  levels = paste0("p_tri=",  sort(unique(d$p_tri))))
d$rho_lab    <- factor(paste0("rho=",   d$rho),    levels = paste0("rho=",    sort(unique(d$rho))))
d$cent_lab   <- factor(d$centrality, levels = c("degree", "betweenness"))

# ── theme ─────────────────────────────────────────────────────────────────────

th <- theme_minimal(base_size = 10) +
  theme(
    panel.background  = element_rect(fill = "#111", color = NA),
    plot.background   = element_rect(fill = "#1a1a1a", color = NA),
    panel.grid        = element_line(color = "#2a2a2a"),
    text              = element_text(color = "#ccc"),
    axis.text         = element_text(color = "#888"),
    strip.text        = element_text(color = "#aaa", size = 8),
    legend.background = element_rect(fill = "#1a1a1a"),
    plot.title        = element_text(color = "#ddd", size = 11, face = "bold"),
    plot.subtitle     = element_text(color = "#888", size = 8),
  )

d$hub_anchor <- as.logical(d$hub_anchor)
d$hub_lab    <- ifelse(d$n_hubs == 0, "no hubs",
                  ifelse(d$hub_anchor, "hub anchored", "hub free"))
d$hub_lab    <- factor(d$hub_lab, levels = c("no hubs", "hub free", "hub anchored"))

# summary statistics: mean over seeds
agg <- d %>%
  group_by(pa_gamma, p_tri, p_tri_lab, centrality, cent_lab, rho, rho_lab,
           n_hubs, hub_anchor, hub_lab) %>%
  summarise(
    pct_converged      = mean(converged) * 100,
    mean_conv_tick     = mean(convergence_tick),
    mean_final_moves   = mean(final_moves),
    mean_centers       = mean(n_centers),
    mean_corr          = mean(income_height_corr),
    mean_max_floor     = mean(max_floor),
    sd_centers         = sd(n_centers),
    .groups            = "drop"
  )

# ── helpers ───────────────────────────────────────────────────────────────────

heatmap_tile <- function(data, fill_var, fill_lab, title, subtitle = NULL,
                          low = "#1a1a4a", mid = "#4488cc", high = "#ffee44",
                          midpoint = NULL) {
  mp <- if (is.null(midpoint)) mean(data[[fill_var]], na.rm = TRUE) else midpoint
  ggplot(data, aes(x = pa_gamma, y = p_tri_lab, fill = .data[[fill_var]])) +
    geom_tile(color = "#111", linewidth = 0.4) +
    geom_text(aes(label = round(.data[[fill_var]], 1)), color = "#fff",
              size = 2.5, fontface = "bold") +
    facet_grid(rho_lab ~ cent_lab) +
    scale_fill_gradient2(low = low, mid = mid, high = high,
                         midpoint = mp, name = fill_lab, na.value = "#333") +
    scale_x_continuous(breaks = unique(data$pa_gamma)) +
    labs(title = title, subtitle = subtitle,
         x = "PA exponent (gamma)", y = "Triangle closing (p_tri)") +
    th + theme(axis.text.x = element_text(size = 7))
}

# ── open PDF device ───────────────────────────────────────────────────────────

pdf(out_pdf, width = 14, height = 9, bg = "#1a1a1a")

agg0 <- agg %>% filter(n_hubs == 0)   # baseline: no hubs

# ── page 1: number of centers ────────────────────────────────────────────────

p_centers <- heatmap_tile(
  agg0, "mean_centers", "centers",
  title    = "Mean number of spatial centers (local height maxima)",
  subtitle = "Averaged over 5 seeds. Rows: ρ (income–centrality coupling). Cols: centrality toggle.",
  low = "#1a4a1a", mid = "#88cc44", high = "#ffee44",
  midpoint = median(agg$mean_centers)
)
print(p_centers)

# ── page 2: convergence rate ─────────────────────────────────────────────────

p_conv_rate <- heatmap_tile(
  agg0, "pct_converged", "% runs",
  title    = "Convergence rate (% of 5 seeds that settled within 1000 ticks)",
  subtitle = "100% = all seeds converged; 0% = all remained churning.",
  low = "#4a1a1a", mid = "#cc4444", high = "#44cc44",
  midpoint = 50
)
print(p_conv_rate)

# ── page 3: mean convergence tick ────────────────────────────────────────────

p_conv_tick <- heatmap_tile(
  agg0, "mean_conv_tick", "ticks",
  title    = "Mean convergence tick (or final tick if not converged)",
  subtitle = "Lower = settled faster. Non-convergent runs hit the 1000-tick ceiling.",
  low = "#44cc44", mid = "#cccc44", high = "#cc4444",
  midpoint = 500
)
print(p_conv_tick)

# ── page 4: persistent churn ─────────────────────────────────────────────────

p_churn <- heatmap_tile(
  agg0, "mean_final_moves", "moves",
  title    = "Mean moves-per-sweep at final tick",
  subtitle = "Near 0 = settled. High = persistent gentrification frontier.",
  low = "#1a3a4a", mid = "#4488aa", high = "#ff6644",
  midpoint = median(agg$mean_final_moves)
)
print(p_churn)

# ── page 5: income–height correlation ────────────────────────────────────────

p_corr <- heatmap_tile(
  agg0, "mean_corr", "rho_ih",
  title    = "Income–height correlation at final tick",
  subtitle = "Positive = rich on top (expected). Near 0 = no sorting. Negative = inversion.",
  low = "#4a1a1a", mid = "#888888", high = "#44aaff",
  midpoint = 0
)
print(p_corr)

# ── page 6: max floor ────────────────────────────────────────────────────────

p_floor <- heatmap_tile(
  agg0, "mean_max_floor", "floors",
  title    = "Mean max floor (tower height at core)",
  subtitle = "Taller towers = denser agglomeration. Controlled by r (height cost) held fixed at 0.1.",
  low = "#1a1a3a", mid = "#4444cc", high = "#ffee44",
  midpoint = median(agg$mean_max_floor)
)
print(p_floor)

# ── page 7: γ slices — centers vs γ by p_tri ─────────────────────────────────

p_slice_centers <- ggplot(
    agg %>% filter(rho == 0),
    aes(x = pa_gamma, y = mean_centers, color = p_tri_lab, group = p_tri_lab)
  ) +
  geom_line(linewidth = 1) +
  geom_point(size = 2) +
  geom_ribbon(aes(ymin = mean_centers - sd_centers,
                  ymax = mean_centers + sd_centers,
                  fill = p_tri_lab), alpha = 0.15, color = NA) +
  facet_wrap(~ cent_lab) +
  scale_color_manual(values = c("#ff6644","#44aaff","#44cc88"), name = NULL) +
  scale_fill_manual( values = c("#ff6644","#44aaff","#44cc88"), name = NULL) +
  labs(
    title    = "Centers vs PA exponent γ  (ρ=0, ribbon = ±1 SD across seeds)",
    subtitle = "The monocentricity transition: where the curves cross 1.",
    x = "PA exponent (gamma)", y = "mean centers"
  ) +
  th
print(p_slice_centers)

# ── page 8: degree vs betweenness comparison at ρ=0 ─────────────────────────

comp <- agg0 %>% filter(rho == 0) %>%
  select(pa_gamma, p_tri_lab, centrality, mean_centers, pct_converged) %>%
  pivot_wider(names_from = centrality,
              values_from = c(mean_centers, pct_converged))

p_cent_compare <- ggplot(comp, aes(x = mean_centers_degree,
                                    y = mean_centers_betweenness,
                                    color = p_tri_lab)) +
  geom_abline(slope = 1, intercept = 0, color = "#555", linetype = "dashed") +
  geom_point(aes(size = pa_gamma), alpha = 0.85) +
  scale_color_manual(values = c("#ff6644","#44aaff","#44cc88"), name = "p_tri") +
  scale_size_continuous(range = c(2, 6), name = "γ") +
  labs(
    title    = "Degree vs betweenness centrality: center count (ρ=0)",
    subtitle = "Points above the diagonal: betweenness → more centers. Below: degree → more centers.",
    x = "mean centers (degree centrality)",
    y = "mean centers (betweenness centrality)"
  ) +
  th
print(p_cent_compare)

# ── page 9: spatial bid-rent profiles for selected runs (seed=1) ─────────────

sel_params <- expand.grid(
  pa_gamma = c(0.0, 1.0, 3.0),
  p_tri    = c(0.0, 0.5),
  stringsAsFactors = FALSE
)

state_plots <- list()
for (i in seq_len(nrow(sel_params))) {
  gam <- sel_params$pa_gamma[i]
  tri <- sel_params$p_tri[i]
  sf  <- file.path(runs_dir,
         sprintf("state_sweep_degree_rho0_γ%.1f_tri%.2f_s1.csv", gam, tri))
  if (!file.exists(sf)) next

  st <- read.csv(sf)
  st$is_hub <- as.logical(st$is_hub)

  col_agg <- st %>%
    group_by(x, y) %>%
    summarise(height = max(floor) + 1L, .groups = "drop")

  if (nrow(col_agg) == 0) next
  peak <- col_agg[which.max(col_agg$height), ]
  col_agg$dist <- sqrt((col_agg$x - peak$x)^2 + (col_agg$y - peak$y)^2)
  bins <- col_agg %>%
    mutate(db = floor(dist) + 0.5) %>%
    group_by(db) %>%
    summarise(mh = mean(height), .groups = "drop")

  nc_val <- d %>%
    filter(pa_gamma == gam, p_tri == tri, centrality == "degree",
           rho == 0, seed == 1) %>%
    pull(n_centers)
  nc_lab <- if (length(nc_val) > 0) nc_val[1] else "?"

  pp <- ggplot(col_agg, aes(dist, height)) +
    geom_point(color = "#4499ff", alpha = 0.35, size = 1) +
    geom_line(data = bins, aes(db, mh), color = "#ffee44",
              linewidth = 1, inherit.aes = FALSE) +
    labs(title    = sprintf("γ=%.1f  p_tri=%.2f", gam, tri),
         subtitle = sprintf("centers=%s", nc_lab),
         x = "dist", y = "height") +
    th + theme(plot.title = element_text(size = 9))
  state_plots[[length(state_plots) + 1]] <- pp
}

if (length(state_plots) > 0) {
  np <- length(state_plots)
  ncols <- min(3L, np)
  nrows <- ceiling(np / ncols)
  combined <- wrap_plots(state_plots, ncol = ncols, nrow = nrows) +
    plot_annotation(title = "Bid-rent profiles  (degree centrality, ρ=0, seed=1)")
  print(combined)
}

# ── page 10: hub anchor effect ───────────────────────────────────────────────

hub_comp <- agg %>%
  filter(rho == 0) %>%
  group_by(pa_gamma, p_tri_lab, cent_lab, hub_lab) %>%
  summarise(mean_centers = mean(mean_centers),
            pct_converged = mean(pct_converged), .groups = "drop")

p_hub_centers <- ggplot(hub_comp,
    aes(x = pa_gamma, y = mean_centers, color = hub_lab, group = hub_lab)) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 2) +
  facet_grid(p_tri_lab ~ cent_lab) +
  scale_color_manual(
    values = c("no hubs" = "#888", "hub free" = "#44aaff", "hub anchored" = "#ff8800"),
    name = NULL) +
  labs(title = "Effect of hub anchor on center count  (rho=0, averaged over seeds)",
       subtitle = "Orange = hub pinned to grid center; blue = hub moves freely; grey = no hubs.",
       x = "PA exponent (gamma)", y = "mean centers") +
  th

p_hub_conv <- ggplot(hub_comp,
    aes(x = pa_gamma, y = pct_converged, color = hub_lab, group = hub_lab)) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 2) +
  facet_grid(p_tri_lab ~ cent_lab) +
  scale_color_manual(
    values = c("no hubs" = "#888", "hub free" = "#44aaff", "hub anchored" = "#ff8800"),
    name = NULL) +
  labs(title = "Effect of hub anchor on convergence rate  (rho=0)",
       x = "PA exponent (gamma)", y = "% converged") +
  th

print(p_hub_centers)
print(p_hub_conv)

# ── page 12: summary table ────────────────────────────────────────────────────

# simple text summary: extreme cases
extremes <- bind_rows(
  agg %>% slice_min(mean_centers,   n=3) %>% mutate(highlight="fewest centers"),
  agg %>% slice_max(mean_centers,   n=3) %>% mutate(highlight="most centers"),
  agg %>% slice_max(pct_converged,  n=3) %>% mutate(highlight="most convergent"),
  agg %>% slice_min(mean_conv_tick, n=3, with_ties=FALSE) %>% mutate(highlight="fastest"),
)

p_table <- ggplot() +
  annotate("text", x=0, y=1, hjust=0, vjust=1,
           color="#ccc", size=3.2, family="mono",
           label = paste(
             capture.output(
               print(extremes %>%
                 select(highlight, pa_gamma, p_tri, centrality, rho,
                        n_hubs, hub_anchor, mean_centers, pct_converged, mean_conv_tick) %>%
                 arrange(highlight) %>%
                 as.data.frame(),
               digits=2, row.names=FALSE)
             ),
             collapse="\n"
           )) +
  xlim(0, 1) + ylim(0, 1) +
  labs(title = "Extreme-case summary") +
  th + theme(axis.text=element_blank(), axis.title=element_blank(),
             panel.grid=element_blank())
print(p_table)

dev.off()
cat("Report written to:", out_pdf, "\n")
