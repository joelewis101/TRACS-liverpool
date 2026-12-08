
library(tidyverse)
library(here)
library(expm)
library(bayesplot)
library(gt)
library(gtsummary)
library(kableExtra)
library(gtsummary)
library(patchwork)
library(brms)
library(cmdstanr)
library(bayesplot)
library(ivs)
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


# care - the environmental data here does not use the manual cleaned version -
# so don't put environmental results in manuscript

df <-
  read_csv(here("data/processed/collated_micro_results_linked_to_metadata.csv"))

df_exp <-
  read_csv(here("data/processed/redcap/exposures_processed20250717-1055.csv"))

df_abx <-
  read_csv(here("data/processed/redcap/abexp_processed20250717-1055.csv")) |>
  mutate(abx_end_date = if_else(record_id == 126 & abx_name == "Metronidazole" & abx_end_date == "2024-11-13", as.Date("2023-11-13"), abx_end_date))

df_pt <-
  read_csv(here("data/processed/redcap/demographics_processed20250717-1055.csv"))

df_adm <-
  read_csv(here("data/processed/redcap/admission_processed20250717-1055.csv"))


df_cfs <-
  read_csv(here("data/processed/redcap/cfs_processed20250717-1055.csv")) |>
    group_by(record_id) |>
    summarise(mean_cfs = mean(cfs, na.rm = TRUE))


df_sum_cds <-
  read_csv(here("data/processed/redcap/cds_processed20250717-1055.csv")) |>
    select(-c(redcap_event_name, date_cds, research_staff, care_dependency_score_complete)) |>
    pivot_longer(-record_id) |>
    group_by(record_id, name) |>
    summarise(mean_cds = mean(value, na.rm = TRUE))  |>
    group_by(record_id) |>
    summarise(sum_cds = sum(mean_cds, na.rm = TRUE))

df_pt_metadata <-
  df_pt |>
  left_join(
    df_adm |>
      select(record_id, location, admission_date, admitted_from),
    by = join_by(record_id == record_id)
  ) |>
  mutate(age = as.numeric(difftime(date_of_approach, date_of_birth)) / 365.25) |>
  left_join(df_cfs, by = join_by(record_id)) |>
  left_join(df_sum_cds, by = join_by(record_id)) |>
  group_by(record_id) |>
    slice(1)


df_pt_metadata <-
df_pt_metadata |>
  ungroup() |>
  left_join(
    df_exp |>
      group_by(record_id) |>
      arrange(record_id, date) |>
      slice(1) |>
      select(record_id, date, animal_exp, overseas_travel, hospital_admissions) |>
      left_join(
        df_abx |>
          select(record_id, abx_start_date) |>
          unique(),
        join_by(record_id == record_id, closest(date > abx_start_date))
      ) |> mutate(
        abx =
          case_when(
            is.na(abx_start_date) ~ "No",
            difftime(abx_start_date, date, units = "days") < 90 ~ "Yes",
            TRUE ~ "No"
          )
      ),
    by = "record_id"
  ) 


df_states <-
  df |>
  filter(source == "Human") |>
  group_by(record_id) |>
  mutate(t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
	 esbl = if_else(e_coli == "Yes" | k_pn == "Yes", 1, 0)) |>
select(record_id, t, esbl)



## get antimicrobial expousure into a start-stop format

df_abx_mod <-
  df_abx |>
    mutate(record_id = paste0(record_id, "_PS")) |>
    inner_join(
      df |>
        filter(source == "Human") |>
        group_by(record_id) |>
        summarise(t_0 = min(date_collected)),
      by = "record_id"
    ) |>
    mutate(
      abx_start_date =
        case_when(
          record_id == "120_PS" & abx_name == "Teicoplanin" ~ as.Date("2024-02-09"),
          record_id == "69_PS" & abx_name == "Doxycycline" ~ as.Date("2023-09-03"),
          TRUE ~ abx_start_date
        ),
	   abx_end_date = 
	     case_when(
          record_id == "33_PS" & abx_name == "Cefalexin" ~ as.Date("2023-06-26"),
	  TRUE ~ abx_end_date)
    ) |>
    mutate(record_id,
      abx_name,
      t_start = as.numeric(difftime(abx_start_date, t_0, units = "days")),
      t_end = as.numeric(difftime(abx_end_date, t_0, units = "days")),
      .keep = "used"
    ) |>
    arrange(record_id, t_start) |>
    filter(!(is.na(t_start) & is.na(t_end))) |> # reomve abx without any dates
    mutate(
      t_end = if_else(is.na(t_end), t_start + 5, t_end), # assume 5d course for missing start or end dates
      t_start = if_else(is.na(t_start), t_end - 5, t_start)
    ) |>
    select(record_id, abx_name, t_start, t_end)

df_abx_mod <-
df_abx_mod |>
  mutate(t_end = t_end + 1) |> # ivs enforce [)
  mutate(range = iv(t_start, t_end)) |>
    group_by(record_id, abx_name) |>
    reframe(range = iv_groups(range)) |>
    mutate(t_start = iv_start(range),
	   t_end = iv_end(range)) |>
    select(record_id, abx_name, t_start, t_end)
   
# combine all abx together

df_ab <-
df_abx_mod |>
  select(-abx_name) |>
  mutate(range = iv(t_start, t_end)) |>
    group_by(record_id) |>
    reframe(range = iv_groups(range)) |>
    mutate(t_start = iv_start(range),
	   t_end = iv_end(range)) |>
    select(record_id,t_start, t_end)

  ## plot

  # baseline charcteristics

df_pt_metadata |>
  mutate(
    location = case_when(
      grepl("Whiston", location) ~ "Whiston",
      grepl("Broad Green", location) ~ "Broad Green",
      grepl("Ward 17B|Ward 29", location) ~ "Aintree",
      TRUE ~ location
    )
  ) |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) |>
  # filter(!grepl("Ward 17B|Ward 29|Ward 9", location)) |>
  tbl_summary(
    include = c(age, mean_cfs, sum_cds, animal_exp, overseas_travel, hospital_admissions, abx),
    by = location, # split table by group
    missing = "no" # don't list missing data separately
  ) |>
  add_n() |> # add column with total number of non-missing observations
  add_p(  test.args = all_tests("fisher.test") ~ list(simulate.p.value = TRUE, B = 1e5
        )) |> # test for a difference between groups
  modify_header(label = "**Variable**") |> # update the column header
  add_overall() |>
  bold_labels() |>
  as_gt() |>
  gtsave(file = here("tables/hum_t1.html"))

df |>
  # filter(location != "Aintree") |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(
    fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days"))),
    n = n()
  ) |>
  arrange(record_id, date_collected) |>
  group_by(record_id, location, source) |>
  summarise(
    e_coli = if_else(any(e_coli == "Yes"), "Yes", "No"),
    k_pn = if_else(any(k_pn == "Yes"), "Yes", "No")
  ) |>
  mutate(location = recode_values(location, from = location_lookup$from, to = location_lookup$to)) |>
  group_by(location, source) |>
  summarise(
    prop_ec = sum(e_coli == "Yes", na.rm = TRUE) / length(!is.na(e_coli)),
    lci_ec = binom.test(sum(e_coli == "Yes", na.rm = TRUE), length(!is.na(e_coli)))$conf.int[[1]],
    uci_ec = binom.test(sum(e_coli == "Yes", na.rm = TRUE), length(!is.na(e_coli)))$conf.int[[2]],
    prop_kp = sum(k_pn == "Yes", na.rm = TRUE) / length(!is.na(k_pn)),
    lci_kp = binom.test(sum(k_pn == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[1]],
    uci_kp = binom.test(sum(k_pn == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[2]],
    prop_esbl = sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE) / length(!is.na(k_pn)),
    lci_esbl = binom.test(sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[1]],
    uci_esbl = binom.test(sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[2]]
  ) |>
  ungroup() |>
  mutate(
    ec_prop = paste0(round(prop_ec, 2), " (", round(lci_ec, 2), "-", round(uci_ec, 2), ")"),
    kp_prop = paste0(round(prop_kp, 2), " (", round(lci_kp, 2), "-", round(uci_kp, 2), ")"),
    esbl_prop = paste0(round(prop_esbl, 2), " (", round(lci_esbl, 2), "-", round(uci_esbl, 2), ")"),
    .keep = "unused"
  ) |>
  pivot_longer(-c(location, source)) |>
  mutate(location = str_to_title(location)) |>
  pivot_wider(id_cols = location, names_from = (c(source, name)), values_from = value) |>
  kbl(booktabs = TRUE, format = "html") |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st1_prop_esbl_by_site.html"))

df |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days"))),
	 n = n()) |>
  arrange(record_id, date_collected) |>
  group_by(record_id, source) |>
  summarise(e_coli = if_else(any(e_coli == "Yes"), "Yes", "No"),
  k_pn = if_else(any(k_pn == "Yes"), "Yes", "No")) |>
group_by( source) |>
  summarise(
    prop_ec = sum(e_coli == "Yes", na.rm = TRUE) / length(!is.na(e_coli)),
    lci_ec = binom.test(sum(e_coli == "Yes", na.rm = TRUE), length(!is.na(e_coli)))$conf.int[[1]],
    uci_ec = binom.test(sum(e_coli == "Yes", na.rm = TRUE), length(!is.na(e_coli)))$conf.int[[2]],
    prop_kp = sum(k_pn == "Yes", na.rm = TRUE) / length(!is.na(k_pn)),
    lci_kp = binom.test(sum(k_pn == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[1]],
    uci_kp = binom.test(sum(k_pn == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[2]],
    prop_esbl = sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE) / length(!is.na(k_pn)),
    lci_esbl = binom.test(sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[1]],
    uci_esbl = binom.test(sum(k_pn == "Yes" | e_coli == "Yes", na.rm = TRUE), length(!is.na(k_pn)))$conf.int[[2]]
  ) |>
  ungroup() |>
  mutate(
    ec_prop = paste0(round(prop_ec, 2), " (", round(lci_ec, 2), "-", round(uci_ec, 2), ")"),
    kp_prop = paste0(round(prop_kp, 2), " (", round(lci_kp, 2), "-", round(uci_kp, 2), ")"),
    esbl_prop = paste0(round(prop_esbl, 2), " (", round(lci_esbl, 2), "-", round(uci_esbl, 2), ")"),
    .keep = "unused"
  )  |>
  kbl(booktabs = TRUE, format = "html") |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st2_esbl_prop_by_source.html"))

df |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(
    fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days"))),
    n = n()
  ) |>
  slice(1) |>
  group_by(source) |>
  summarise(
    median_n = median(n, na.rm = TRUE),
    lq_n = quantile(n, 0.25, na.rm = TRUE),
    uq_n = quantile(n, 0.75, na.rm = TRUE),
    median_fu_time = median(fu_time, na.rm = TRUE),
    lq_fu_time = quantile(fu_time, 0.25, na.rm = TRUE),
    uq_fu_time = quantile(fu_time, 0.75, na.rm = TRUE)
  ) |>
  mutate(
    source,
    n_samples_per_person = paste0(round(median_n, 0), " (", round(lq_n, 0), "-", round(uq_n, 0), ")"),
    fu_time = paste0(round(median_fu_time, 0), " (", round(lq_fu_time, 0), "-", round(uq_fu_time, 0), ")"),
    .keep = "none"
  ) |>
  kbl(booktabs = TRUE, format = "html") |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st3a_fu_time_by_source.html"))



df |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(
    fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days"))),
    n = n()
  ) |>
  slice(1) |>
  group_by(source, location) |>
  summarise(
    median_n = median(n, na.rm = TRUE),
    lq_n = quantile(n, 0.25, na.rm = TRUE),
    uq_n = quantile(n, 0.75, na.rm = TRUE),
    median_fu_time = median(fu_time, na.rm = TRUE),
    lq_fu_time = quantile(fu_time, 0.25, na.rm = TRUE),
    uq_fu_time = quantile(fu_time, 0.75, na.rm = TRUE)
  ) |>
  mutate(
    location = recode_values(location, from = location_lookup$from, to = location_lookup$to),
    source,
    n_samples_per_person = paste0(round(median_n, 0), " (", round(lq_n, 0), "-", round(uq_n, 0), ")"),
    fu_time = paste0(round(median_fu_time, 0), " (", round(lq_fu_time, 0), "-", round(uq_fu_time, 0), ")"),
    .keep = "none"
  ) |>
  arrange(source, location) |>
  kbl(booktabs = TRUE, format = "html") |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st3b_fu_time_by_location.html"))


df |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(
    fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days"))),
    n = n()
  ) |>
  slice(1) |>
  group_by(source) |>
  summarise(
            total_fu_time = sum(fu_time, na.rm = TRUE),
            total_n_samples = sum(n)
  ) |>
  # mutate(
  #   location = recode_values(location, from = location_lookup$from, to = location_lookup$to),
  # ) |>
  # arrange(source, location) |>
  kbl(booktabs = TRUE, format = "html") |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st3c_total_fu_time.html"))


df |>
  select(record_id, location, source, date_collected, e_coli, k_pn) |>
  group_by(record_id) |>
  mutate(fu_time = max(as.numeric(difftime(date_collected, min(date_collected), units = "days")))) |>
  arrange(record_id, date_collected) |>
  slice(1) |>
  filter(source == "Human") |>
  group_by(location) |>
  mutate(esbl = (k_pn == "Yes" | e_coli == "Yes")) |>
  filter(!is.na(esbl)) |>
  count(esbl) |>
  pivot_wider(names_from = esbl, values_from = n) |>
  janitor::clean_names() |>
  ungroup() |>
  select(c(false, true)) ->  cs
  chisq.test(cs)

df |>
  filter( !is.na(e_coli)) |>
  mutate(esbl = if_else(e_coli == "Yes" | k_pn == "Yes", "Yes" , "No")) |>
  select(source, e_coli, k_pn, esbl) |>
  pivot_longer(-source) |>
  group_by(source, name) |>
  summarise(n = sum(value == "Yes", na.rm = TRUE),
	    N = sum(!is.na(value)),
	    prop = n/N)



p_a <-
  df |>
  filter(source == "Human", ) |>
  group_by(record_id) |>
  mutate(
    t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
    e_coli = if_else(e_coli == "Yes", 1, 0),
    k_pn = if_else(k_pn == "Yes", 1, 0),
    esbl = if_else(e_coli == 1 | k_pn == 1, 1, 0)
  ) |>
  arrange(record_id) |>
  select(record_id, t, location, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location)) |>
  filter(name == "esbl", !is.na(value)) |>
  mutate(
    value = if_else(value == 1, "Colonised", "Uncolonised"),
    value = factor(value, levels = c("Uncolonised", "Colonised"))
  ) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) |>
  ggplot(aes(t, fill = value)) +
  geom_histogram() +
  facet_wrap(~location, scales = "free_x", ncol = 6) +
  theme_bw() +
  labs(fill = "ESBL status") +
  # xlim(c(-1, NA)) +
  labs(
    x = "Day since enrollment in study", y = "Count"
  ) +
  scale_fill_manual(values = pal_viridis(option = "B")(4)[c(3, 1)]) +
  theme(axis.text.x = element_text(angle = 45, hjust = 1))

p_b <-
  df |>
  filter(source == "Human") |>
  group_by(record_id) |>
  mutate(
    t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
    e_coli = if_else(e_coli == "Yes", 1, 0),
    k_pn = if_else(k_pn == "Yes", 1, 0),
    esbl = if_else(e_coli == 1 | k_pn == 1, 1, 0)
  ) |>
  arrange(record_id) |>
  select(record_id, t, location, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location)) |>
  filter(name == "esbl", !is.na(value)) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) |>
  ggplot(aes(t, value)) +
  geom_smooth(method = "lm", color = "black") +
  # geom_smooth(span = 4) +
  # geom_smooth(aes(y=stage(value, after_stat = pmax(0,pmin(1, y)))),
  #             method='loess', span=100) +
  facet_grid(~location, scales = "free_x") +
  facet_grid(. ~ location, scales = "free") +
  coord_cartesian(ylim = c(0, 0.5)) +
  theme_bw() +
  labs(
    x = "Day since enrollment in study", y = "ESBL prevalence"
  )

df_lr <-
df |>
  filter(source == "Human") |>
  group_by(record_id) |>
  mutate(t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
	 e_coli = if_else(e_coli == "Yes", 1, 0),
	 k_pn = if_else(k_pn == "Yes", 1, 0),
	 esbl = if_else(e_coli == 1 | k_pn == 1, 1,0)) |>
  arrange(record_id) |>
  select(record_id, t, location, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location))  |>
  filter(name == "esbl", !is.na(value)) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) 


m_blr <-
brm(value ~ t + location, data = df_lr)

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
  ggplot(aes(name, med, ymin = lci, ymax = uci)) +
  geom_point()+
  geom_errorbar(width = 0) +
  coord_flip() +
  theme_bw() + 
  geom_hline(yintercept = 0,linetype = "dashed") +
  labs(y = "Value", x = "Parameter")

ggsave(here("plots/hum_sf1_lr_output.pdf"), p_lr ,width = 4, height = 3)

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
  mutate(
    parameter = name,
    value = paste0(sp_dc(med, 3), " (", sp_dc(lci, 3), " - ", sp_dc(uci, 3), ")"),
    .keep = "none"
  ) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st4_lr_output.html"))
# plot abx

p_d <-
  expand.grid(record_id = unique(df_abx_mod$record_id), abx_name = unique(df_abx_mod$abx_name), t = -98:max(df_abx_mod$t_end)) |>
  left_join(
    df_abx_mod,
    by = join_by(record_id == record_id, abx_name == abx_name, between(t, t_start, t_end, bounds = "[)"))
  ) |>
  mutate(value = if_else(!is.na(t_start), 1, 0)) |>
  select(record_id, abx_name, t, value) |>
  unique() |>
  left_join(
    df_pt_metadata |>
      mutate(
        record_id = paste0(record_id, "_PS"),
        location,
        .keep = "none"
      ) |>
      unique(),
    by = "record_id"
  ) |>
  mutate(
  location = case_when(
		       grepl("Whiston", location) ~ "Whiston",
		       grepl("Broad Green", location) ~ "Broad Green",
		       grepl("Ward 17B|Ward 29", location) ~ "Aintree",
		       TRUE ~ location)) |>
  group_by(abx_name) |>
  # filter(sum(value) > 10, !grepl("Aintree", location)) |>
  group_by(t, location, abx_name) |>
  summarise(prop = sum(value) / length(value)) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) |>
  ggplot(aes(t, prop, color = location)) +
  geom_line() +
  facet_wrap( ~abx_name) +
  scale_color_brewer(type = "qual") +
  theme_bw()


max_t_by_loc <-
df |>
  filter(source == "Human") |>
  group_by(record_id) |>
  mutate(t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
	 e_coli = if_else(e_coli == "Yes", 1, 0),
	 k_pn = if_else(k_pn == "Yes", 1, 0),
	 esbl = if_else(e_coli == 1 | k_pn == 1, 1,0)) |>
  arrange(record_id) |>
  select(record_id, t, location, e_coli, k_pn, esbl) |>
  pivot_longer(-c(record_id, t, location))  |>
  filter(name == "esbl", !is.na(value)) |>
group_by(location) |>
  summarise(max_t = max(t))

max_t_by_person <-
  df |>
  filter(source == "Human") |>
  group_by(record_id) |>
  mutate(
    t = as.numeric(difftime(date_collected, min(date_collected), units = "days")),
    e_coli = if_else(e_coli == "Yes", 1, 0),
    k_pn = if_else(k_pn == "Yes", 1, 0),
    esbl = if_else(e_coli == 1 | k_pn == 1, 1, 0)
  ) |>
  arrange(record_id) |>
  group_by(record_id) |>
  summarise(max_t = max(t))

p_tot_exp_by_site <-
  df_abx_mod |>
    left_join(max_t_by_person, by = "record_id") |>
    filter(t_end > 0) |>
    mutate(t_start = if_else(t_start < 0, 0, t_start)) |>
    mutate(t_end = if_else(t_end > t_end, t_end, t_end)) |>
    mutate(total_exposure = t_end - t_start) |>
    left_join(
      df_pt_metadata |>
        mutate(
          record_id = paste0(record_id, "_PS"),
          location,
          .keep = "none"
        ) |>
        unique(),
      by = "record_id"
    ) |>
    mutate(
      location = case_when(
        grepl("Whiston", location) ~ "Whiston",
        grepl("Broad Green", location) ~ "Broad Green",
        grepl("Ward 17B|Ward 29", location) ~ "Aintree",
        TRUE ~ location
      )
    ) |>
    mutate(
      location =
        recode_values(location, from = location_lookup$from, to = location_lookup$to)
    ) |>
    group_by(abx_name, location) |>
    summarise(total_days = sum(total_exposure)) |>
    mutate(abx_name = as.factor(abx_name)) |>
    ggplot(aes(fct_reorder(abx_name, total_days, sum), total_days)) +
    geom_col() +
    coord_flip() +
    facet_wrap(~location, scales = "free_x", ncol = 6) +
    theme_bw() +
    labs(y = "Total days of exposure", x = "Antibiotic")


p_tot_exp <-
  df_abx_mod |>
    left_join(max_t_by_person, by = "record_id") |>
    filter(t_end > 0) |>
    mutate(t_start = if_else(t_start < 0, 0, t_start)) |>
    mutate(t_end = if_else(t_end > t_end, t_end, t_end)) |>
    mutate(total_exposure = t_end - t_start) |>
    left_join(
      df_pt_metadata |>
        mutate(
          record_id = paste0(record_id, "_PS"),
          location,
          .keep = "none"
        ) |>
        unique(),
      by = "record_id"
    ) |>
    mutate(
      location = case_when(
        grepl("Whiston", location) ~ "Whiston",
        grepl("Broad Green", location) ~ "Broad Green",
        grepl("Ward 17B|Ward 29", location) ~ "Aintree",
        TRUE ~ location
      )
    ) |>
    mutate(
      location =
        recode_values(location, from = location_lookup$from, to = location_lookup$to)
    ) |>
    group_by(abx_name, location) |>
    summarise(total_days = sum(total_exposure)) |>
    mutate(abx_name = as.factor(abx_name)) |>
    ggplot(aes(fct_reorder(abx_name, total_days, sum), total_days)) +
    geom_col() +
    coord_flip() +
    theme_bw() +
    labs(y = "Total days of exposure", x = "Antibiotic")


  df_abx_mod |>
    left_join(max_t_by_person, by = "record_id") |>
    filter(t_end > 0) |>
    mutate(t_start = if_else(t_start < 0, 0, t_start)) |>
    mutate(t_end = if_else(t_end > t_end, t_end, t_end)) |>
    mutate(total_exposure = t_end - t_start) |>
    left_join(
      df_pt_metadata |>
        mutate(
          record_id = paste0(record_id, "_PS"),
          location,
          .keep = "none"
        ) |>
        unique(),
      by = "record_id"
    ) |>
    mutate(
      location = case_when(
        grepl("Whiston", location) ~ "Whiston",
        grepl("Broad Green", location) ~ "Broad Green",
        grepl("Ward 17B|Ward 29", location) ~ "Aintree",
        TRUE ~ location
      )
    ) |>
    mutate(
      location =
        recode_values(location, from = location_lookup$from, to = location_lookup$to)
    ) |>
    group_by(abx_name) |>
    summarise(total_days = sum(total_exposure)) |>
    arrange(desc(total_days)) |>
    janitor::adorn_totals("row") |>
    kbl(booktabs = TRUE) |>
    kable_styling(bootstrap_options = "striped") |>
    save_kable(file = here("tables/hum_st5_abx_exposure.html"))


  
p_abx_prev_by_site <-
  expand.grid(record_id = unique(df_abx_mod$record_id), abx_name = unique(df_abx_mod$abx_name), t = -98:max(df_abx_mod$t_end)) |>
  left_join(
    df_abx_mod,
    by = join_by(record_id == record_id, abx_name == abx_name, between(t, t_start, t_end, bounds = "[)"))
  ) |>
  mutate(value = if_else(!is.na(t_start), 1, 0)) |>
  select(record_id, abx_name, t, value) |>
  unique() |>
  left_join(
    df_pt_metadata |>
      mutate(
        record_id = paste0(record_id, "_PS"),
        location,
        .keep = "none"
      ) |>
      unique(),
    by = "record_id"
  ) |>
  mutate(
    location = case_when(
      grepl("Whiston", location) ~ "Whiston",
      grepl("Broad Green", location) ~ "Broad Green",
      grepl("Ward 17B|Ward 29", location) ~ "Aintree",
      TRUE ~ location
    )
  ) |>
  # filter(!grepl("Aintree", location)) |>
  group_by(record_id, location, t) |>
  mutate(value = if_else(any(value == 1), 1, 0)) |>
  group_by(t, location) |>
  summarise(prop = sum(value) / length(value)) |>
  left_join(max_t_by_loc, by = "location") |>
  filter(t <= max_t) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) |>
  ggplot(aes(t, prop)) +
  geom_line() +
  geom_smooth() +
  facet_wrap(~location, scales = "free_x", ncol = 6) + 
  xlim(c(-10, NA)) +
  theme_bw() +
  labs(
    x = "Day since enrollment in study", y = "Proportion Receiving\nAntibiotic"
  )

(p_tot_exp + plot_spacer()) /  p_tot_exp_by_site / p_abx_prev_by_site  + plot_annotation(tag_levels = "A") + plot_layout(heights = c(1,1,0.5))

ggsave(here("plots/hum_sf2_abx_exposure.pdf"), width = 10, height = 9 )




# model - logreg at baseline ESBl carriage -----------------------------------------
 

df_adm_state <-
  df_states |>
  group_by(record_id) |>
  arrange(record_id, t) |>
  slice(1) |> 
    left_join(
	      df_pt_metadata |>
	mutate(record_id = paste0(record_id, "_PS")),
      by = join_by(record_id)) |>
  mutate(
  location = case_when(
		       grepl("Whiston", location) ~ "Whiston",
		       grepl("Broad Green", location) ~ "Broad Green",
		       grepl("Ward 17B|Ward 29", location) ~ "Aintree",
		       TRUE ~ location)) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) 
  # filter(!grepl("Aintree", location)) 

m5 <-
  brm(esbl ~ age + sex + sum_cds + hospital_admissions + abx + (1 | location), data = df_adm_state, family = bernoulli(link = 'logit'), cores = 4, control = list(adapt_delta = 0.99))

m5$fit |>
  mcmc_intervals_data(prob_outer = 0.95,regex_pars = "b_|r_") |>
  select(parameter, ll, m, hh) |>
  pivot_longer(-parameter) |>
  mutate(
	 value = if_else(parameter == "b_age", value * 10, value),
	 value = if_else(parameter == "b_sum_cds", value * 10, value),
	 value = exp(value)) |>
  pivot_wider(id_cols = parameter) |>
  mutate(
    str = paste0(round(m, 2), " (", round(ll, 2), "-", round(hh, 2), ")"),
  ) |>
  filter(parameter != "b_Intercept") |>
select(parameter, str) |>
  kbl(booktabs = TRUE, format = "html") |>
    kable_styling(bootstrap_options = "striped") |>
    save_kable(file = here("tables/hum_st6_baseline_logreg.html"))

# fit MSM models ----------------------------------------------------------

  # make data frame with ab covariate


generate_model_df <- function(t_states, states, abx_start, abx_end) {
  # Function to generate modelling dataframe
  # pass it a vector of states and the time at which they were measured
  # and a vector of antibiotoc start and stop times
  # it will segments with start and end times, with censored states assigned NA

  if (length(t_states) != length(states) | length(abx_start) != length(abx_end)) {
    stop("vector length discrepancies in generate_model_df")
  }

  dfstates <-
    tibble(t = t_states, state = states)

  intervals_a <- iv(t_states[1:(length(t_states) - 1)], t_states[2:length(t_states)])
  intervals_b <- iv(abx_start, abx_end)
  n_intervalsa <- length(intervalsa)

  iv_locate_splits(c(intervals_a, intervals_b)) |>
    mutate(
      t_start = iv_start(key),
      t_end = iv_end(key)
    ) |>
    as_tibble() |>
    mutate(abx = map_int(loc, \(x) if_else(length(x) == 1 & all(x <= n_intervalsa), 0, 1))) |>
    left_join(
      dfstates,
      by = join_by(t_start == t),
    ) |>
    left_join(
      dfstates,
      by = join_by(t_end == t),
      suffix = c("_start", "_end")
    ) |>
    select(-c(key, loc))
}


listout <- list()
i <- 1

for (pid in unique(df_states$record_id)) {
  print(paste0("pid: ", pid))
  df_current_states <-
    df_states |>
    filter(record_id == pid) |>
    unique() |>
    arrange(t)

  if (nrow(df_current_states) > 1) {   # single state measurememts are dropped
    if (!pid %in% df_abx$record_id) {
      print("no abx exposure")  # just return the same state df if no abx
      df_out <-
        df_current_states |>
        mutate(
          t_start = lag(t),
          t_end = t,
          state_end = esbl,
          state_start = lag(state_end),
	  abx = 0
        ) |>
        select(record_id, t_start, t_end, abx, state_start, state_end) |>
        filter(!is.na(t_start))
    } else {
      df_current_abx <-
        df_ab |>
        filter(record_id == pid) |>
        filter(!(t_end < min(df_current_states$t, t_start > max(df_current_states$t))))

      df_out <-
        generate_model_df(df_current_states$t, df_current_states$esbl, df_current_abx$t_start, df_current_abx$t_end) |>
	mutate(record_id = pid)

      # need to have first state that is not NA

      while (is.na(df_out$state_start[1])) {
        df_out <- df_out[-1, ]
      }
    }
    listout[[i]] <- df_out
    i <- i + 1
  }
}



# add location back in, cds, recode NA esbl -> -1

df_mod <-
  bind_rows(listout) |>
  left_join(
    df_pt_metadata |>
      mutate(
        record_id = paste0(record_id, "_PS"),
        location,
        age,
        sex,
        .keep = "none"
      ) |>
      unique(),
    by = "record_id"
  ) |>
  mutate(
    location = case_when(
      grepl("Whiston", location) ~ "Whiston",
      grepl("Broad Green", location) ~ "Broad Green",
      grepl("Ward 17B|Ward 29", location) ~ "Aintree",
      TRUE ~ location
    )
  ) |>
  # filter(!grepl("Ward 17B|Aintree", location)) |>
  mutate(
    location = gsub("Ward 11, |Ward 9, |Bevan 2 - ", "", location),
    sex = if_else(sex == "Male", 1, 0)
  ) |>
  mutate(
    location =
      recode_values(location, from = location_lookup$from, to = location_lookup$to)
  ) |>
  # add cfs, age, gender
  left_join(
    df_sum_cds |>
      mutate(
        record_id = paste0(record_id, "_PS"),
        sum_cds,
        .keep = "none"
      ) |>
      unique(),
    by = "record_id"
  ) |>
  # recode NAs
  mutate(
    state_start = if_else(is.na(state_start), -1, state_start),
    state_end = if_else(is.na(state_end), -1, state_end)
  )

df_mod <-
  df_mod |>
  filter(!is.na(sum_cds))

cds_centile <-
  df_mod$sum_cds |>
  scale() |>
  quantile()
# df_mod$sum_cds |> scale() |> quantile()

location_lookup_mod <-
df_mod |> 
  ungroup() |>
  select(location) |>
  unique() |>
  mutate(location_id = 1:n())

mod_bin <- cmdstan_model(here("R/msm/hmm_bin_2s_ranef.stan"))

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
    covs = cbind(df_mod$abx, scale(df_mod$sum_cds)),
    #covs = as.matrix(rep(c(0), nrow(df_mod))),
    site = df_mod |>
      left_join(location_lookup_mod, by = "location") |>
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
  max_treedepth = 15,
  parallel_chains = 4
  # output_dir = here("data")
)


p_modop <-
 mcmc_intervals_data(model_fit$draws(), regex_pars = "beta|q|a0|a1", prob_outer = 0.95) |>
   mutate(parameter_type = 
	  case_when(
		    grepl("^a", parameter) ~ "Site effect",
		    grepl("beta", parameter) ~ "Covariate effect",
		    grepl("q", parameter) ~ "State transition parameters")) |>
   mutate(parameter = 
	  case_when(
		    parameter == "beta_10[2]" ~ "CDS [10]",
		    parameter == "beta_10[1]" ~ "ABx [10]",
		    parameter == "beta_01[2]" ~ "CDS [01]",
		    parameter == "beta_01[1]" ~ "ABx [01]",
		    grepl("a01", parameter) ~ gsub("\\[|\\]", " ", parameter),
		    parameter == "q[1]" ~ "q[01]",
		    parameter == "q[2]" ~ "q[10]",
		    TRUE ~ parameter)) |>
   mutate(parameter = 
	  case_when(
		    grepl("a01", parameter) ~ paste0(gsub("a01", "Site", parameter),"[01]"),
		    TRUE ~ parameter)) |>
   ggplot(aes(x = parameter, y = m, ymin = ll, ymax = hh)) +
   geom_point() +
   geom_errorbar(width = 0) +
   coord_flip() +
   facet_wrap(~ parameter_type, ncol = 1, scales = "free", space = "free_y") +
   geom_hline(yintercept = 0,linetype = "dashed" ) +
   theme_bw() +
   labs( x= "Parameter", y = "Value")
 



# simulations ----------------------------------

q <- function(q01, q10, a01, b01_1, b10_1, b01_2, b10_2) {
  q <- matrix(
    data = c(-q01 * exp( a01 + b01_1 + b01_2), q01 * exp(a01 + b01_1 + b01_2), q10 * exp(b10_1 + b10_2), -q10 * exp(b10_1 + b10_2)),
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


get_total_time_colonised <- function(start_state = 1, Q, t) {
  return(
total_time_vanloan(Q, t)[start_state,2]
)
}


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

print("Simulating from posterior ...")

# sims cds

sims_df <-
  expand_grid(
    t = 0:30,
    model_fit$draws(
      format = "draws_matrix"
    ) |>
      as_tibble(rownames = "draw") |>
      janitor::clean_names() |>
      select(matches("draw|q_|beta_.*[2]"))
  ) |>
  rowwise() |>
  mutate(
    pr_1_q1cds = pr_state1(
      initial_p1 = 0,
      q = q(q_1, q_2, a01 = 0, b01_1 = 0, b10_1 = 0, b01_2 = beta_01_2 * cds_centile[2], b10_2 = (beta_10_2 * cds_centile[2])),
      t = t
    ),
    pr_1_q3cds = pr_state1(
      initial_p1 = 0,
      q = q(q_1, q_2, a01 = 0, b01_1 = 0, b10_1 = 0, b01_2 = beta_01_2 * cds_centile[4], b10_2 = beta_10_2 * cds_centile[4]),
      t = t
    )
  )

sim_df_summary <-
  sims_df |>
  ungroup() |>
  select(matches("^t|draw|pr_1_")) |>
  pivot_longer(-c(t, draw)) |>
  group_by(t, name) |>
  summarise(
    pr_1_med = median(value),
    lci = quantile(value, 0.25),
    llci = quantile(value, 0.1),
    uci = quantile(value, 0.75),
    uuci = quantile(value, 0.9),
    .groups = "keep"
  ) |>
  mutate(name = if_else(grepl("q1", name), "25th", "75th"))

sims_df_abx <-
  expand_grid(
    t = 0:30,
    model_fit$draws(
      format = "draws_matrix"
    ) |>
      as_tibble(rownames = "draw") |>
      janitor::clean_names() |>
      select(matches("draw|q_|beta_.*[1]"))
  ) |>
  rowwise() |>
  mutate(
    pr_1_abx = pr_state1(
      initial_p1 = 0,
      q = q(q_1, q_2, a01 = 0, b01_2 = 0, b10_2 = 0, b01_1 = beta_01_1, b10_1 = beta_10_1),
      t = t
    ),
    pr_1_noabx = pr_state1(
      initial_p1 = 0,
      q = q(q_1, q_2, a01 = 0, b01_1 = 0, b10_1 = 0, b01_2 = 0 , b10_2 = 0),
      t = t
    )
  )

sim_df_summary_abx <-
  sims_df_abx |>
  ungroup() |>
  select(matches("^t|draw|pr_1_")) |>
  pivot_longer(-c(t, draw)) |>
  group_by(t, name) |>
  summarise(
    pr_1_med = median(value),
    lci = quantile(value, 0.25),
    llci = quantile(value, 0.1),
    uci = quantile(value, 0.75),
    uuci = quantile(value, 0.9),
    .groups = "keep"
  ) |>
  mutate(name = if_else(grepl("noabx", name), "Unexposed", "Exposed"))


p_cds <-
    sim_df_summary |>
    mutate(name = if_else(grepl("q1", name), "25th", "75th")) |>
      ggplot(aes(t,pr_1_med, ymin = llci, ymax = uuci, color = name, fill = name)) +
      geom_line() +
      geom_ribbon(alpha = 0.2, color = NA) +
      theme_bw() +
      labs(color = "cds centile", fill = "cds centile", x = "t (days)", y = "Pr(colonised)")

    (p_modop | p_cds) + plot_annotation(tag_levels = "A")

  # ggsave(here("fig2.pdf"), width = 8, height = 4)

  # mean time colonised

mean_state_time_summary_cds <-
  model_fit$draws(format = "draws_df") |>
  # as_tibble() |>
  janitor::clean_names() |>
  select(matches("draw|q_|beta_.*")) |>
  mutate(
    draw,
    q_1,
    q_2,
    beta_01_quantile1 = beta_01_2 * cds_centile[2],
    beta_10_quantile1 = beta_10_2 * cds_centile[2],
    beta_01_quantile3 = beta_01_2 * cds_centile[4],
    beta_10_quantile3 = beta_10_2 * cds_centile[4],
    .keep = "none"
  ) |>
  pivot_longer(-c(draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.*)") |>
  mutate(parameter = paste0("b", parameter)) |>
  pivot_wider(id_cols = c(draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
  rowwise() |>
  mutate(mean_state_time_0 = get_total_time_colonised(
    start_state = 1,
    Q = q(q01 = q_1, q10 = q_2, a01 = 0, b01_1 = b01, b10_1 = b10, b10_2 = 0, b01_2 = 0), t = 7
  )) |>
  ungroup() |>
  select(draw, covariate, mean_state_time_0) |>
  pivot_longer(-c(draw, covariate)) |>
  group_by(covariate, name) |>
  summarise(
    med = median(value),
    lci = quantile(value, 0.25),
    llci = quantile(value, 0.025),
    uci = quantile(value, 0.975),
    uuci = quantile(value, 0.75),
    .groups = "keep"
  )

mean_state_time_summary_cds |>
  mutate(
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    ),
    covariate = case_when(
      grepl("3", covariate) ~ "75th Centile\n(CDS = 33)",
      grepl("1", covariate) ~ "25th Centile\n(CDS = 69)"
    )
  ) |>
  ungroup() |>
  # filter(covariate %in% c(2,3,4)) |>
  ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
  geom_point() +
  geom_errorbar(width = 0) +
  facet_wrap(~name, scales = "free") +
  coord_flip() +
  theme_bw() +
  labs(x = "Care Dependency\nScale", y = "Predicted Total Days\nin State over 7 days")

soujourn_time_summary_cds <-
  model_fit$draws(format = "draws_df") |>
  # as_tibble() |>
  janitor::clean_names() |>
  select(matches("draw|q_|beta_.*")) |>
  mutate(
    draw,
    q_1,
    q_2,
    beta_01_quantile1 = beta_01_2 * cds_centile[2],
    beta_10_quantile1 = beta_10_2 * cds_centile[2],
    beta_01_quantile3 = beta_01_2 * cds_centile[4],
    beta_10_quantile3 = beta_10_2 * cds_centile[4],
    .keep = "none"
  ) |>
  pivot_longer(-c(draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.*)") |>
  mutate(parameter = paste0("b", parameter)) |>
  pivot_wider(id_cols = c(draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
  rowwise() |>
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

p_sojourn_cds <-
  soujourn_time_summary_cds |>
  mutate(
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    ),
    covariate = case_when(
      grepl("3", covariate) ~ "75th centile",
      grepl("1", covariate) ~ "25th centile"
    )
  ) |>
  # filter(covariate %in% c(2,3,4)) |>
  ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
  geom_point() +
  geom_errorbar(width = 0) +
  facet_wrap(~name, scales = "free_x") +
  coord_flip() +
  theme_bw() +
  labs(x = "CDS", y = "Mean time in state (days)") +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))
# scale_y_continuous(trans = "log10")

soujourn_time_summary_abx <-
  model_fit$draws(format = "draws_df") |>
  # as_tibble() |>
  janitor::clean_names() |>
  select(matches("draw|q_|beta_.*")) |>
  mutate(
    draw,
    q_1,
    q_2,
    beta_01_abx = beta_01_1,
    beta_10_abx = beta_10_1,
    beta_01_noabx = 0,
    beta_10_noabx = 0,
    .keep = "none"
  ) |>
  pivot_longer(-c(draw, q_1, q_2), names_to = c("parameter", "covariate"), names_pattern = "beta_(.*)_(.*)") |>
  mutate(parameter = paste0("b", parameter)) |>
  pivot_wider(id_cols = c(draw, q_1, q_2, covariate), names_from = parameter, values_from = value) |>
  rowwise() |>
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

p_sojourn_abx <-
soujourn_time_summary_abx |>
  mutate(
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    ),
    covariate = case_when(
      grepl("^abx", covariate) ~ "Exposed",
      grepl("noabx", covariate) ~ "Unexposed",
    )
  ) |>
  ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
  geom_point() +
  geom_errorbar(width = 0) +
  facet_wrap(~name, scales = "free_x") +
  coord_flip() +
  theme_bw() +
  labs(x = "Antimicrobial", y = "Mean time in state (days)") +
  theme(axis.text.x = element_text(angle = 45,hjust = 1))


soujourn_time_site_summary <-
  model_fit$draws(format = "draws_df") |>
  janitor::clean_names() |>
  select(matches("draw|q_|a01.*")) |>
  pivot_longer(-c(draw, q_1, q_2), names_to = "covariate") |>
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

 p_sojourn_site <-    
   soujourn_time_site_summary |>
   filter(grepl("0", name)) |>
   mutate(covariate = gsub("a01_","", covariate)) |>
   mutate(
     covariate = recode_values(covariate, from = as.character(location_lookup_mod$location_id), to = location_lookup_mod$location),
     name = case_when(
       grepl("0", name) ~ "ESBL Uncolonised",
       grepl("1", name) ~ "ESBL Colonised"
     )) |>
   ggplot(aes(covariate, med, ymin = llci, ymax = uuci)) +
   geom_point() +
   geom_errorbar(width = 0, inherit.aes = TRUE) +
   facet_grid(~name, scales = "free") +
   coord_flip() +
   theme_bw() +
   labs(y = "Mean time in state (days)", x = "Study Site") + 
  theme(axis.text.x = element_text(angle = 45,hjust = 1))

p_sim_cds <-
  sim_df_summary |>
  ggplot(aes(t, pr_1_med, ymin = lci, ymax = uci, color = name, fill = name)) +
  geom_line() +
  geom_ribbon(alpha = 0.2, color = NA) +
  geom_ribbon(aes(t, pr_1_med, ymin = llci, ymax = uuci), alpha = 0.1, color = NA, data = sim_df_summary) +
  theme_bw() +
  labs(color = "CDS centile", fill = "CDS centile", x = "Time (days)", y = "Pr(ESBL colonised)") +
  xlim(c(0, 20)) +
  scale_fill_manual(values = viridis_pal(option = "C")(5)[c(2,4)]) +
  scale_color_manual(values = viridis_pal(option = "C")(5)[c(2,4)])

p_sim_abx <-
  sim_df_summary_abx |>
  ggplot(aes(t, pr_1_med, ymin = lci, ymax = uci, color = name, fill = name)) +
  geom_line() +
  geom_ribbon(alpha = 0.2, color = NA) +
  geom_ribbon(aes(t, pr_1_med, ymin = llci, ymax = uuci), alpha = 0.1, color = NA, data = sim_df_summary_abx) +
  theme_bw() +
  labs(color = "Antimicrobial", fill = "Antimicrobial", x = "Time (days)", y = "Pr(ESBL colonised)") +
  xlim(c(0,20)) +
  scale_fill_manual(values = viridis_pal(option = "C")(5)[c(2,4)]) +
  scale_color_manual(values = viridis_pal(option = "C")(5)[c(2,4)])

p_a / p_b / ((p_sim_cds / p_sim_abx ) | (p_sojourn_cds / p_sojourn_abx/ p_sojourn_site) ) + plot_layout(heights = c(0.25,0.25,1.2)) + plot_annotation(tag_levels = "A")

ggsave(here("plots/hum_plot1.pdf"), width = 10, height = 9 )

## tables ----------------------------------

  soujourn_time_summary_cds |>
  mutate(
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    ),
    covariate = case_when(
      grepl("3", covariate) ~ "75th centile",
      grepl("1", covariate) ~ "25th centile"
    )
  ) |>
   ungroup() |>
  mutate(
    `CDS centile` = as.character(covariate),
    state = name,
    mean_time_in_state = paste0(sp_dc(med, 0), " (", sp_dc(llci, 0), " - ", sp_dc(uuci, 0), ")"),
    .keep = "none"
  ) |>
  pivot_wider(id_cols = `CDS centile`, names_from = state, values_from = mean_time_in_state) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st6_sojourn_time_cds.html"))

soujourn_time_summary_abx |>
  mutate(
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    ),
    covariate = case_when(
      grepl("^abx", covariate) ~ "Exposed",
      grepl("noabx", covariate) ~ "Unexposed",
    )
  ) |>
ungroup() |>
  mutate(
    Antimicrobials = as.character(covariate),
    state = name,
    mean_time_in_state = paste0(sp_dc(med, 0), " (", sp_dc(llci, 0), " - ", sp_dc(uuci, 0), ")"),
    .keep = "none"
  ) |>
  pivot_wider(id_cols = Antimicrobials, names_from = state, values_from = mean_time_in_state) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st7_sojourn_time_abx.html"))


soujourn_time_site_summary |>
  filter(grepl("0", name)) |>
  mutate(covariate = gsub("a01_", "", covariate)) |>
  mutate(
    covariate = recode_values(covariate, from = as.character(location_lookup_mod$location_id), to = location_lookup_mod$location),
    name = case_when(
      grepl("0", name) ~ "ESBL Uncolonised",
      grepl("1", name) ~ "ESBL Colonised"
    )
  ) |>
  ungroup() |>
  mutate(
    Site = as.character(covariate),
    state = name,
    mean_time_in_state = paste0(sp_dc(med, 0), " (", sp_dc(llci, 0), " - ", sp_dc(uuci, 0), ")"),
    .keep = "none"
  ) |>
  pivot_wider(id_cols = Site, names_from = state, values_from = mean_time_in_state) |>
  kbl(booktabs = TRUE) |>
  kable_styling(bootstrap_options = "striped") |>
  save_kable(file = here("tables/hum_st8_sojourn_time_site.html"))

