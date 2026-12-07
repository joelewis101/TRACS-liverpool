
library(tidyverse)
library(here)
library(expm)
library(bayesplot)
library(gtsummary)
library(kableExtra)
library(gtsummary)
library(patchwork)
library(brms)
library(cmdstanr)
library(bayesplot)
library(ivs)
library(readxl)
library(scales)




sp_dc <- function(n,k) {
format(round(n, k), nsmall = k)
}

location_lookup <- tribble(
  ~from, ~to,
  "Broad Green", "Hospital A",
  "Aintree", "Hospital B",
  "Whiston", "Hospital C",
  "Longmoor House", "Intermediate care",
  "Longmoor house", "Intermediate care",
  "Estuary House", "Care home A",
  "Estuary house", "Care home A",
  "Walton Manor", "Care home B"
)

location_colours <- c(
  "Care_A"                 = "#009E73", # Estuary house
  "Care_B"                 = "#0072B2", # Walton Manor
  "Hospital_A"             = "#56B4E9", # Broad Green
  "Hospital_B"             = "#E69F00", # Aintree
  "Hospital_C"             = "#D55E00", # Whiston
  "Intermediate_care"      = "#F0E442", # Longmoor house
  "Other/Unknown location" = "#999999"
) # catch-all for any unmapped location.x value

df <-
  read_csv(here("data/processed/micro/manually_cleaned/TRACS_environment_merged_locations_V5_final.sv.csv")) |>
  mutate(date = as.Date(date, format = "%d/%m/%Y"))

# descriptive plots and stats -------------------------------------

p_a <-
  df |>
  group_by(record_id) |>
  group_by(record_id) |>
  mutate(
    t = as.numeric(difftime(date, min(date), units = "days")),
    esbl = if_else(e_coli == "Yes" | k_pn == "Yes", "1", "0"),
    swab_type_simple = if_else(swab_type_simple == "Taps", "Sink", swab_type_simple)
  ) |>
arrange(record_id) |>
  select(record_id, t, location, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location))  |>
  filter(name == "esbl", !is.na(value)) |>
  mutate(value = if_else(value == 1, "Colonised", "Uncolonised"),
	 value = factor(value, levels = c("Uncolonised", "Colonised")))  |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) |>
  ggplot(aes(t, fill  = value)) +
  geom_histogram() +
  facet_wrap(~ location, scales = "free_x", ncol = 6) +
  theme_bw() +
  labs(fill = "ESBL status") +
  # xlim(c(0, NA)) +
  labs(
    x = "Day since site enrollment in study", y = "Count") +
  scale_fill_manual(values = pal_viridis(option = "B")(4)[c(3,1)]) +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))
  

p_b <- 
  df |>
  # filter(source == "Human") |>
  group_by(record_id) |>
  mutate(
    t = as.numeric(difftime(date, min(date), units = "days")),
    value = if_else(e_coli == "Yes" | k_pn == "Yes", "1", "0"),
    swab_type_simple = if_else(swab_type_simple == "Taps", "Sink", swab_type_simple)
  ) |>
  mutate(value = if_else(value == 1, "Colonised", "Uncolonised"),
	 value = factor(value, levels = c("Uncolonised", "Colonised")))  |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) |>
  mutate(surface_type = str_wrap(surface_type, width = 10)) |>
  ggplot(aes(fct_infreq(swab_type_simple), fill = value)) +
  geom_bar() +
  coord_flip() +
  theme_bw() +
  facet_grid(surface_type ~ location, scales = "free", space = "free_y") +
  labs(fill = "ESBL status") +
  labs(x = "", y = "Count") +
  scale_fill_manual(values = pal_viridis(option = "B")(4)[c(3,1)]) +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))

p_c <-
  df |>
    # filter(source == "Human") |>
    group_by(record_id) |>
    mutate(
      t = as.numeric(difftime(date, min(date), units = "days")),
      esbl = if_else(e_coli == "Yes" | k_pn == "Yes", 1, 0)
    ) |>
    arrange(record_id, t) |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) |>
    ggplot(aes(t, esbl, color = fct_rev(surface_type), fill = fct_rev(surface_type))) +
    geom_smooth(method = "lm") +
    # geom_point() +
    facet_wrap(. ~ location, scales = "free_x", ncol = 6) +
    coord_cartesian(ylim = c(0,0.15)) +
    theme_bw() +
    labs(y = "ESBL prevalence") +
  labs(
    x = "Day since site enrollment in study", fill = "", color = "") +
  scale_color_manual(values = pal_viridis(option = "B")(6)[c(2,5)]) +
  scale_fill_manual(values = pal_viridis(option = "B")(6)[c(2,5)]) +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))
    # coord_flip()

p_sfig <-
  df |>
    filter(surface_type == "Premise plumbing") |>
    group_by(record_id) |>
    mutate(
      t = as.numeric(difftime(date, min(date), units = "days")),
      esbl = if_else(e_coli == "Yes" | k_pn == "Yes", 1, 0)
    ) |>
    arrange(record_id, t) |>
    ggplot(aes(t, esbl, color = location_type)) +
    geom_smooth(method = "lm") +
    # geom_point() +
    facet_grid(category ~ location_type, scales = "free_x") +
    coord_cartesian(ylim = c(0,0.15)) +
    theme_bw() +
    labs(y = "ESBL prevalence") 
    # coord_flip()

p_a / p_b / p_c + plot_layout(heights = c(1,1,1)) + plot_annotation(tag_levels = "A")

# ggsave(here("plots/env_plot1.pdf"), width = 12, height = 8)

# lm 



df_lr <-
df |>
  group_by(record_id) |>
  mutate(t = as.numeric(difftime(date, min(date), units = "days")),
	 e_coli = if_else(e_coli == "Yes", 1, 0),
	 k_pn = if_else(k_pn == "Yes", 1, 0),
	 esbl = if_else(e_coli == 1 | k_pn == 1, 1,0)) |>
  arrange(record_id) |>
  select(record_id, t, location, surface_type, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location, surface_type))  |>
  filter(name == "esbl", !is.na(value)) |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) 


m_blr <-
brm(value ~ t + location + surface_type, data = df_lr, control = list(max_treedepth = 15))

p_lr <-
as_draws_df(m_blr) |>
  pivot_longer(everything()) |>
  mutate(value = if_else(name == "b_t", value * 10, value)) |>
  group_by(name) |>
  summarise(
	    lci = quantile(value, 0.025),
	    uci = quantile(value, 0.975),
	    med = quantile(value, 0.5)) |>
  filter(grepl("b_", name)) |>
  mutate(name = gsub("b_", "", name)) |>
  mutate(name = gsub("location", "Location: ", name)) |>
  mutate(name = gsub("surface_type", "Sample type: ", name)) |>
  ggplot(aes(name, med, ymin = lci, ymax = uci)) +
  geom_point()+
  geom_errorbar(width = 0) +
  coord_flip() +
  theme_bw() + 
  geom_hline(yintercept = 0,linetype = "dashed") +
  labs(y = "Value", x = "Parameter")

ggsave(here("plots/env_sf1.pdf"), p_lr ,width = 4, height = 3)

as_draws_df(m_blr) |>
  pivot_longer(everything()) |>
  mutate(value = if_else(name == "b_t", value * 10, value)) |>
  group_by(name) |>
  summarise(
    lci = quantile(value, 0.025),
    uci = quantile(value, 0.975),
    med = quantile(value, 0.5)
  ) |>
  filter(grepl("b_", name)) |>
  mutate(name = gsub("b_", "", name)) |>
  mutate(name = gsub("location", "Location: ", name)) |>
  mutate(name = gsub("surface_type", "Sample type: ", name)) |>
  mutate(
    parameter = name,
    value = paste0(sp_dc(med, 4), " (", sp_dc(lci, 4), " - ", sp_dc(uci, 4), ")"),
    .keep = "none"
  ) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/env_st1.html"))

##### modelling ----------------------------

df_mod <-
df |>
    # filter(source == "Human") |>
    group_by(record_id) |>
    mutate(
      t = as.numeric(difftime(date, min(date), units = "days")),
      esbl = if_else(e_coli == "Yes" | k_pn == "Yes", "1", "0"),
      # swab_type_simple = if_else(swab_type_simple == "Taps", "Sink", swab_type_simple)
    ) |>
    arrange(record_id, t) |>
    filter(!is.na(esbl)) |>
    mutate(
      t_start = lag(t),
      t_end = t,
      state_end = esbl,
      state_start = lag(state_end)
    ) |>
    mutate(
      swab_type_drain = if_else(swab_type_simple == "Drain", 1, 0),
      swab_type_hightouch = if_else(grepl("Computer|Furniture|Surface", swab_type_simple), 1, 0),
      swab_type_toilet = if_else(swab_type_simple == "Toilet", 1, 0),
      swab_type_shower = if_else(swab_type_simple == "Shower head", 1, 0),
      swab_type_sink = if_else(grepl("Sink|Taps", swab_type_simple), 1, 0),
      swab_type_plumbing = if_else(surface_type == "Premise plumbing", 1,0)
    ) |>
    # select(matches("swab_type_")) |>
    # ungroup() |>
    # count(swab_type_simple, swab_type_drain, swab_type_hightouch, swab_type_toilet, swab_type_shower, swab_type_sink)
    #
    select(
      record_id,
      location,
      swab_type_drain,
      swab_type_hightouch,
      swab_type_toilet,
      swab_type_shower,
      swab_type_sink,
      t_start,
      t_end,
      state_start,
      state_end
    ) |>
    filter(!is.na(t_start))

mod_location_lookup <-
df_mod |> 
  ungroup() |>
  select(location) |>
  unique() |>
  mutate(location_id = 1:n())



mod_bin <- cmdstan_model(here("R/msm/hmm_bin_2s_ranef_env.stan"))

mod_list <-
  list(
    debug = 0,
    N = length(unique(df_mod$record_id)),
    n = nrow(df_mod),
    N_sites = length(unique(df_mod$location)),
    n_obs = df_mod |>
      group_by(record_id) |>
      summarise(n_obs = n()) |>
      pull(n_obs),
    t_start = df_mod$t_start,
    t_end = df_mod$t_end,
    state_start = df_mod$state_start,
    state_end = df_mod$state_end,
    covs = cbind(df_mod$swab_type_hightouch, df_mod$swab_type_drain,  df_mod$swab_type_toilet, df_mod$swab_type_sink),
    #covs = as.matrix(rep(c(0), nrow(df_mod))),
    site = df_mod |>
      left_join(mod_location_lookup, by = "location") |>
      pull(location_id)
    )

model_fit <- mod_bin$sample(
  data = mod_list,
  chains = 4,
  iter_warmup = 1000,
  iter_sampling = 1000,
  refresh = 100,
  adapt_delta = 0.99,
  # step_size = step_size,
  # max_treedepth = 15,
  parallel_chains = 4
  # output_dir = here("data")
)

 # mcmc_pairs(model_fit$draws(), regex_pars = "beta|q")

 mcmc_intervals(model_fit$draws(), regex_pars = "beta|q|a0|a1")


 mcmc_intervals_data(model_fit$draws(), regex_pars = "beta|q|a0|a1", prob_outer = 0.95) |>
   # mutate(parameter_type = 
	  # case_when(
		 #    grepl("^a", parameter) ~ "Site effect",
		 #    grepl("beta", parameter) ~ "Covariate effect",
		 #    grepl("q", parameter) ~ "State transition parameters")) |>
   # mutate(parameter = 
	  # case_when(
		 #    parameter == "beta_10[2]" ~ "CDS [10]",
		 #    parameter == "beta_10[1]" ~ "ABx [10]",
		 #    parameter == "beta_01[2]" ~ "CDS [01]",
		 #    parameter == "beta_01[1]" ~ "ABx [01]",
		 #    grepl("a01", parameter) ~ gsub("\\[|\\]", " ", parameter),
		 #    parameter == "q[1]" ~ "q[01]",
		 #    parameter == "q[2]" ~ "q[10]",
		 #    TRUE ~ parameter)) |>
   # mutate(parameter = 
	  # case_when(
		 #    grepl("a01", parameter) ~ paste0(gsub("a01", "Site", parameter),"[01]"),
		 #    TRUE ~ parameter)) |>
   ggplot(aes(x = parameter, y = m, ymin = ll, ymax = hh)) +
   geom_point() +
   geom_errorbar(width = 0) +
   coord_flip() 
   # facet_wrap(~ parameter_type, ncol = 1, scales = "free", space = "free_y") +
   # geom_hline(yintercept = 0,linetype = "dashed" ) +
   # theme_bw() +
   # labs( x= "Parameter", y = "Value")


q <- function(q01, q10, a01, b01, b10) {
  q <- matrix(
    data = c(-q01 * exp( a01 + sum(b01)), q01 * exp(a01 + sum(b01)), q10 * exp(sum(b10)), -q10 * exp(sum(b10))),
    byrow = TRUE,
    nrow = 2,
    ncol = 2
  )
  return(q)
}

#given an inital probability of being in state 1 initial_p1,
#q matrix q and time t, output the probabiity of being in state 1 at time t
pr_state1 <- function(initial_p1, q, t) {
  f <- matrix(
    data = c(1 - initial_p1, initial_p1),
    ncol = 2, nrow = 1, byrow = TRUE
  )
  return((f %*% expm(q * t))[1, 2])
}



print("Simulating from posterior ...")



  sims_df <-
    expand_grid(
      t = 0:30,
      model_fit$draws(
        format = "draws_df"
      ) |>
        # as_tibble() |>
        janitor::clean_names() |>
        select(matches("draw|q_|beta_.*")) |>
	mutate(beta_01_0 = 0, beta_10_0 = 0)
    ) |>
    pivot_longer(-c(t, draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.)") |>
    mutate(parameter = paste0("b", parameter)) |>
    pivot_wider(id_cols = c(t, draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
    rowwise() |>
    mutate(
      pr_1 = pr_state1(
        initial_p1 = 0,
        q = q(q_1, q_2, a01 = 0, b01 = b01, b10 = b10),
        t = t)
      # ),
      # pr_1_covs0 = pr_state1(
      #   initial_p1 = 0,
      #   q = q(q_1, q_2, a01 = 0, b01 = 0, b10 = 0),
      #   t = t
      # )
    )

  sim_df_summary <-
    # bind_rows(
      sims_df |>
        ungroup() |>
        group_by(t, covariate) |>
        summarise(
          pr_1_med = median(pr_1),
          lci = quantile(pr_1, 0.25),
          llci = quantile(pr_1, 0.05),
          uci = quantile(pr_1, 0.75),
          uuci = quantile(pr_1, 0.95),
          .groups = "keep"
        )
      # sims_df |>
      #   ungroup() |>
      #   group_by(t) |>
      #   summarise(
      #     pr_1_med = median(pr_1),
      #     lci = quantile(pr_1, 0.25),
      #     llci = quantile(pr_1, 0.025),
      #     uci = quantile(pr_1, 0.75),
      #     uuci = quantile(pr_1, 0.975),
      #     .groups = "keep"
      #   ) |>
      #   mutate(covariate = "0")
    # )


swab_type_lookup <- tribble(
  ~from, ~to, ~order,
  "1", "High Touch\nSurface", 5,
  "0", "Shower", 4,
  "2", "Drain", 1,
  "3", "Toilet", 3,
  "4", "Sink", 2
) |>
arrange(order)
   
sim_df_summary <-
  sim_df_summary |>
  ungroup() |>
  mutate(
    covariate = recode_values(covariate, from = swab_type_lookup$from, to = swab_type_lookup$to),
    covariate = factor(covariate, levels = swab_type_lookup$to)
  )

p_sim_prev <-
sim_df_summary |>
    ggplot(aes(t, pr_1_med, ymin = lci, ymax = uci, color = covariate, fill = covariate)) +
    geom_line() +
    geom_ribbon(alpha = 0.3, color = NA) +
    geom_ribbon(aes(t, pr_1_med, ymin = llci, ymax = uuci, fill = covariate), color = NA, alpha = 0.07, data = sim_df_summary) +
    theme_bw() +
    scale_fill_manual(values = pal_viridis(option = "C")(6)[1:5]) +
    scale_color_manual(values = pal_viridis(option = "C")(6)[1:5]) +
    labs(color = "Sample\nLocation", 
	 fill = "Sample\nLocation",
         x = "Time (days)",
         y = "Pr(ESBL colonisation)") +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))

    soujourn_time_summary <-
      model_fit$draws(format = "draws_df") |>
      # as_tibble() |>
      janitor::clean_names() |>
      select(matches("draw|q_|beta_.*")) |>
      mutate(beta_01_0 = 0, beta_10_0 = 0) |>
      pivot_longer(-c(draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.)") |>
      mutate(parameter = paste0("b", parameter)) |>
      pivot_wider(id_cols = c(draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
      mutate(mean_state_time_0 = 1 / (q_1 * exp(b01)), mean_state_time_1 = 1 / (q_2 * exp(b10))) |>
      ungroup() |>
      select(draw, covariate, mean_state_time_0, mean_state_time_1) |>
      pivot_longer(-c(draw, covariate)) |>
      group_by(covariate, name) |>
      summarise(
        med = median(value),
        lci = quantile(value, 0.25),
        llci = quantile(value, 0.025),
        uci = quantile(value, 0.75),
        uuci = quantile(value, 0.975),
        .groups = "keep"
      )

 p_soj_time <-    
   soujourn_time_summary |>
   mutate(
     covariate = recode_values(covariate, from = swab_type_lookup$from, to = swab_type_lookup$to),
     covariate = factor(covariate, levels = rev(swab_type_lookup$to)),
     name = case_when(
       grepl("0", name) ~ "ESBL Uncolonised",
       grepl("1", name) ~ "ESBL Colonised"
     )
   ) |>
   # filter(covariate %in% c(2,3,4)) |>
   ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
   geom_point() +
   geom_errorbar(width = 0, inherit.aes = TRUE) +
   facet_grid(~name, scales = "free") +
   coord_flip() +
   scale_y_continuous(trans = "log10") +
   theme_bw() +
   labs(y = "Mean time in state (days)", x = "Sample Type") +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))
 # theme_bw()

    soujourn_time_site_summary <-
     model_fit$draws(format = "draws_df") |>
      # as_tibble() |>
      janitor::clean_names() |>
      select(matches("draw|q_|a01.*")) |>
      pivot_longer(-c(draw, q_1, q_2), names_to = "covariate") |>
      # mutate(parameter = paste0("b", parameter)) |>
      mutate(mean_state_time_0 = 1 / (q_1 * exp(value)), mean_state_time_1 = 1 / (q_2)) |>
      ungroup() |>
      select(draw, covariate, mean_state_time_0, mean_state_time_1) |>
      pivot_longer(-c(draw, covariate)) |>
      group_by(covariate, name) |>
      summarise(
        med = median(value),
        lci = quantile(value, 0.25),
        llci = quantile(value, 0.025),
        uci = quantile(value, 0.75),
        uuci = quantile(value, 0.975),
        .groups = "keep"
      )

 p_soj_time_site <-    
   soujourn_time_site_summary |>
   filter(grepl("0", name)) |>
   mutate(covariate = gsub("a01_","", covariate)) |>
   mutate(
     covariate = recode_values(covariate, from = as.character(mod_location_lookup$location_id), to = mod_location_lookup$location),
     covariate = recode_values(covariate, from = location_lookup$from, to = location_lookup$to),
     # covariate = factor(covariate, levels = rev(swab_type_lookup$to)),
     name = case_when(
       grepl("0", name) ~ "ESBL Uncolonised",
       grepl("1", name) ~ "ESBL Colonised"
     )) |>
   # filter(covariate %in% c(2,3,4)) |>
   ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
   geom_point() +
   geom_errorbar(width = 0, inherit.aes = TRUE) +
   facet_grid(~name, scales = "free") +
   coord_flip() +
   scale_y_continuous(trans = "log10") +
   theme_bw() +
   labs(y = "Mean time in state (days)", x = "Study Site") +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))


p_a / p_c / p_b + ( p_sim_prev + (p_soj_time/ p_soj_time_site)) + plot_layout(heights = c(0.5,0.5,0.8,1.5)) + plot_annotation(tag_levels = "A")


ggsave(here("plots/env_plot1.pdf"), width = 12, height = 11)

# tables


   soujourn_time_summary |>
   mutate(
     covariate = recode_values(covariate, from = swab_type_lookup$from, to = swab_type_lookup$to),
     covariate = factor(covariate, levels = rev(swab_type_lookup$to)),
     name = case_when(
       grepl("0", name) ~ "ESBL Uncolonised",
       grepl("1", name) ~ "ESBL Colonised"
     )
   ) |>  
   ungroup() |>
  mutate(
    swab_type = as.character(covariate),
    state = name,
    mean_time_in_state = paste0(sp_dc(med, 0), " (", sp_dc(llci, 0), " - ", sp_dc(uuci, 0), ")"),
    .keep = "none"
  ) |>
  arrange(swab_type) |>
  pivot_wider(id_cols = swab_type, names_from = state, values_from = mean_time_in_state) |>
  # save_kable(file = here("tables/env_st2.html"))
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/env_st2.html"))

   soujourn_time_site_summary |>
   filter(grepl("0", name)) |>
   mutate(covariate = gsub("a01_","", covariate)) |>
   mutate(
     covariate = recode_values(covariate, from = as.character(mod_location_lookup$location_id), to = mod_location_lookup$location),
     covariate = recode_values(covariate, from = location_lookup$from, to = location_lookup$to),
     # covariate = factor(covariate, levels = rev(swab_type_lookup$to)),
     name = case_when(
       grepl("0", name) ~ "ESBL Uncolonised",
       grepl("1", name) ~ "ESBL Colonised"
     )) |>
   ungroup() |>
  mutate(
    site = as.character(covariate),
    state = name,
    mean_time_in_state = paste0(sp_dc(med, 0), " (", sp_dc(llci, 0), " - ", sp_dc(uuci, 0), ")"),
    .keep = "none"
  ) |>
  arrange(site) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/env_st3.html"))


# total time in state - NOT USED IN FINAL FIG


# from gemini
# --- Method B: Van Loan Block Matrix Trick (Faster & Exact) ---
total_time_vanloan <- function(Q, t) {
  n <- nrow(Q)
  # Construct 2n x 2n block matrix: [Q, I; 0, 0]
  M <- rbind(
    cbind(Q, diag(n)),
    matrix(0, n, 2 * n)
  )
  # The upper-right n x n block of expm(M * t) is the exact integral
  return(expm(M * t)[1:n, (n + 1):(2 * n)])
}

get_total_time_colonised <- function(start_state = 1, Q, t) {
  return(
total_time_vanloan(Q, t)[start_state,2]
)
}

# How to Read the Output Matrix \(L\)
#
# • Rows (\(i\)): Your starting state at \(t = 0\).
# • Columns (\(j\)): The expected cumulative time spent in state \(j\) up to t_horizon.
# • Row Sums: Every row will sum exactly to t_horizon (since an individual must be in one of the states at all times during the interval \([0, t]\)).
# L_exact


mean_state_time_summary <-
  model_fit$draws(format = "draws_df") |>
  # as_tibble() |>
  janitor::clean_names() |>
  select(matches("draw|q_|beta_.*")) |>
  mutate(beta_01_0 = 0, beta_10_0 = 0) |>
  pivot_longer(-c(draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.)") |>
  mutate(parameter = paste0("b", parameter)) |>
  pivot_wider(id_cols = c(draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
  rowwise() |>
  mutate(mean_state_time_0 = get_total_time_colonised(
    start_state = 1,
    Q = q(q01 = q_1, q10 = q_2, a01 = 0, b01 = b01, b10 = b10), t = 100
  )) |>
  ungroup() |>
  select(draw, covariate, mean_state_time_0) |>
  pivot_longer(-c(draw, covariate)) |>
  group_by(covariate, name) |>
  summarise(
    med = median(value),
    lci = quantile(value, 0.25),
    llci = quantile(value, 0.025),
    uci = quantile(value, 0.75),
    uuci = quantile(value, 0.975),
    .groups = "keep"
  )

mean_state_time_summary |>
  # filter(covariate %in% c(2,3,4)) |>
  ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
  geom_point() +
  geom_errorbar(width = 0) +
  facet_wrap(~ name, scales = "free") +
  coord_flip()
  # scale_y_continuous(trans='log10')



