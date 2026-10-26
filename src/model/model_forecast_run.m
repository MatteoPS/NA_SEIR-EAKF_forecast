function model_forecast_run(experiment,run_id,mmdd,seed,num_ens)
%MODEL_FORECAST_RUN  Core model: SEIR-EAKF data assimilation + weekly forecasts.
%
%   model_forecast_run(experiment, run_id, mmdd)
%   model_forecast_run(experiment, run_id, mmdd, seed)
%   model_forecast_run(experiment, run_id, mmdd, seed, num_ens)
%
% experiment  results subtree to write into, e.g. '02-real' or '01-synth/r2'
%             (see setup_paths and config/experiments.csv)
% run_id  row of config/Runs-description.xlsx to run (synthetic 1-140,
%         real incidence 601-604)
% mmdd    prefix for the output filename (the realisation's prefix in
%         config/experiments.csv)
% seed    random seed; defaults to run_id
% num_ens ensemble size; defaults to 150
%
% Loads all inputs, runs the day-by-day assimilation loop, forecasts every
% week, and saves the whole workspace to
% results/<experiment>/model_runs/<mmdd>_<nickname>.mat
%
% The forecast ensembles go to a companion <mmdd>_<nickname>_ens.mat, written
% one forecast week at a time so the whole
% [num_loc x num_times x num_ens x num_forecasts] block never has to be held in
% memory; see read_forecast_ens for the reader side.
%
% The run is reproducible: the same run_id and seed give bit-identical output,
% whenever and on whichever parallel worker it executes. Change the seed to
% draw a different stochastic realisation.

if ~(ischar(experiment) || isstring(experiment))
    error('model_forecast_run:experiment', ...
        ['First argument must be the experiment id (a string), not %s. ' ...
         'The signature is model_forecast_run(experiment, run_id, mmdd, seed, num_ens).'], ...
        class(experiment));
end
paths = setup_paths(experiment);

%%%%%%%%%%%%%%%%%random seed
% two independent streams have to be fixed: MATLAB's, used by rand/randi/
% poissrnd in this file, and the one inside the integrate_model MEX.
if nargin < 4 || isempty(seed)
    seed = run_id;
end
rng(seed, 'twister');
integrate_model(seed);

% getting run info from description tables
truths_description = readtable(paths.truths_description);
runs_description   = read_runs_table(paths);

idx = find_run_row(runs_description, run_id);
nickname  = runs_description.nickname{idx};
truth_id  = runs_description.TruthID{idx};
strain    = runs_description.Strain{idx};
seed_loc  = runs_description.Seed_loc{idx};
flights   = runs_description.Flights{idx};
Commuting = runs_description.Commuting{idx};


truth_nick = truths_description.Truth_nickname{strcmp(truths_description.TruthID, truth_id)};


% Ensemble size
if nargin < 5 || isempty(num_ens)
    num_ens = 150;
end



%%%%%%%%%%%%%%%%%loading data
load(paths.flightsflow);
P=P/365; %daily number of passengers

truth_filename = fullfile(paths.truths, "truth_" + truth_nick + ".mat");
if isfile(truth_filename)
    load(truth_filename);
    num_times=365;
    dailyincidence=truth_noisy_dailyIr_rec(:,1:num_times);
elseif truth_id=='tr00'
    num_times=437; %from January 20, 2020 to  March 31, 2021
    dailyincidence_real = readmatrix(paths.incidence_real);
    dailyincidence=dailyincidence_real(:,1:num_times);
else
    error('No file found matching: %s', truth_filename);
end

% Air-travel scaling for the COVID-19 decline in flying, real-incidence runs
% only. P is built from 2016 passenger data; the scaling profile is a property
% of the experiment (flight_scaling in config/experiments.csv, see
% flight_covid_scaling). "none" multiplies P by exactly 1.0.
exp_row = read_experiments(paths, experiment);
if ismember('flight_scaling', exp_row.Properties.VariableNames)
    flight_variant = string(exp_row.flight_scaling);
else
    flight_variant = "none";
end
if strcmp(truth_id,'tr00')
    flight_scale = flight_covid_scaling(num_times, flight_variant);
else
    flight_scale = ones(1,num_times);   % synthetic truths have no pandemic
end
fprintf('air-travel scaling: %s (day 1 %.3f, mean %.3f, min %.3f)\n', ...
    flight_variant, flight_scale(1), mean(flight_scale), min(flight_scale));

%load commuting data - ZEROS has no commuting
if Commuting == "n"
    load(paths.commutedata);
elseif Commuting == "p"
    load(paths.commutedata_zeros);
else
    error("Commuting must be 'n' (commuting) or 'p' (no commuting)");
end

load(paths.statecodes);
load(paths.population);
load(paths.parafit_vars);

%%%%%%% output filename
all_file_name = fullfile(paths.model_runs, mmdd + "_" + nickname + ".mat");
assert_write_inside_repo(all_file_name);

% Companion file for the raw forecast ensembles. Written incrementally inside
% the forecast block; read back through read_forecast_ens. The name is derived
% from all_file_name so the pair always travels together.
ens_file_name = replace(all_file_name, ".mat", "_ens.mat");
assert_write_inside_repo(ens_file_name);
% A stale companion from an interrupted run would be appended to rather than
% replaced, silently mixing two runs' ensembles, so clear it first.
if isfile(ens_file_name)
    delete(ens_file_name);
end

%inflation in EAKF
%%%%% OEV settings, OEV_case(l,t)=max(OEV_base,obs_ave^OEV_exp);

% lambda / lambda_beta: multiplicative inflation of the alpha and beta
% ensembles, applied whenever their spread falls below the initial spread.
% The parameters persist from day to day, so this inflation balances the
% daily EAKF contraction.
% lambda_obs: inflation of the prior observed variable (dailyIr_prior), which
% is rebuilt by integrate_model every day and so is inflated once per update.
lambda=1.01;
lambda_beta=lambda;
lambda_obs=1.003;
OEV_denom=50;
OEV_base=20;

% Daily lognormal sd of a multiplicative random walk on beta, applied both in
% the assimilation loop and inside the forecast loop, so that transmission can
% vary over time. 0.03/day accumulates sqrt(56)*0.03 = 22% CV on beta over an
% 8-week forecast. Set to 0 to disable the walk.
sigma_beta = 0.03;



%inflation factor for the values of out-of-bound para in checkbound_para.m
flact_checkpara=0;

%inflate observed variable, yes/no
inflate_obs = "yes";
%inflate all the other state variables, yes/no
inflate_sv = "no";
%%%%%%%%%%%%%%%%%%%%% reprobe parameters
doreprobe= "yes";   % yes/no: reinitialize alpha and beta of a few members to their initial draw
reprobe_percent=1;  % what percent of the ensemble to reprobe
reprobe_t=7;        % how often to reprobe (days)
reprobeS= "no";     % yes/no if you're reprobing State Variables


num_loc=size(part,1)-1;
num_mp=size(nl,1);


%%%% forecast settings
forecast_start_after_week = 1;
forecast_stop_after_week = floor(num_times/7)-1;

forecast_weeks = forecast_start_after_week:forecast_stop_after_week;

week_starts_days = forecast_weeks*7;

%forcasting week check
if (forecast_stop_after_week * 7) > num_times
    error('cannot forecast up to week %d, incidence data stop at day %d', forecast_stop_after_week, num_times);
end

%forecast initializations

forecast_struct = struct( 'week_counter', {}, 'start_day', {});
file_name_fore = fullfile(paths.forecasts, "fore_" + nickname);
forecast_num = 0;

% Forecast ensembles: each week's block is written straight to <run>_ens.mat
% through a matfile handle and then cleared, so only one block is ever in
% memory. The stored array is 4-D, [num_loc x num_times x num_ens x
% num_forecasts], indexed by forecast_num in the last dimension;
% read_forecast_ens turns that back into the per-week slab the downstream code
% expects. forecast_struct keeps the scalar metadata only.
ens_mat = matfile(ens_file_name, 'Writable', true);

% The variable must exist with all four dimensions before the first partial
% write, or MATLAB creates it 3-D from that write and every later week fails
% with MATLAB:save:cannotGrowDimensions. Assigning the far corner declares the
% full extent on disk without building the array in memory - it is
% instantaneous and costs no disk until real blocks land on it.
num_forecasts = numel(week_starts_days);
ens_mat.fore_dailyIr(num_loc, num_times, num_ens, num_forecasts) = uint32(0);

%smooth the data: 7 day moving average
obs_case=dailyincidence;
for l=1:num_loc
    for t=1:num_times
        if (t+3)<=num_times
            obs_case(l,t)=(mean(dailyincidence(l,max(1,t-3):min(t+3,num_times))));
        else
            obs_case(l,t)=(mean(dailyincidence(l,max(1,num_times-6):num_times)));
        end
    end
end



%set OEV, observation error variance
OEV_case=zeros(size(dailyincidence));
for l=1:num_loc
    for t=1:num_times
        obs_ave=mean(dailyincidence(l,max(1,t-6):t));

        % Negative-binomial mean-variance form for counts,
        % var = mu + mu^2/k with k = OEV_denom, floored at OEV_base.
        OEV_case(l,t)=max(OEV_base, obs_ave + (obs_ave^2)/OEV_denom);
    end
end
%%%%%%%%%%%%%%%%%%%%%%

%%%%%%%%%%%%%%%%%%%%%%%%%%%%
%initialize model state variable
% Determine random matrix source

rand_vals = rand(num_mp, num_ens);

% Determine base value based on strain
switch strain
    case {"ls", "lo", ""}
        base_val = 0.70;
    case "me"
        base_val = 0.55;
    case {"hi", "hs"}
        base_val = 0.40;
    otherwise
        % Handle unexpected strain
        error("'strain' name not recognise, check run_description");
end

% state variable initialization:
S = C .* (base_val + 0.30 * rand_vals);
Ir=zeros(size(S));
E=zeros(size(S));
Iu = zeros(size(S)); %background seeding adds Pois(C/seed_denom) each day, below



[S,E,Ir,Iu]=checkbound(S,E,Ir,Iu,C);
%initialize parameter
[para]=initialize_para(num_loc,num_ens,parafit,alphamaps,betamap);
%out-of-bound Z,D,mu and theta are resampled across their ranges
for i=1:size(para,1)-length(alphamaps)-length(betamap)
    para(i,para(i,:)<paramin(i))=random('uniform', paramin(i), paramax(i), size(para(i,para(i,:)<paramin(i)))); % selecting random values between the bound for each ensamble out
    para(i,para(i,:)>paramax(i))=random('uniform', paramin(i), paramax(i), size(para(i,para(i,:)>paramax(i))));
end



% Initial exposed: Poisson seeding at ~1 exposed per 5 million, drawn per
% ensemble member. Most metapopulations start empty, so introductions arrive
% through commuting or flights.
E = poissrnd(repmat(C,1,num_ens)./5e6);


%%%%%%%%%%%%%%%%%%%%% reprobe parameters

para_ori=para; %used to re-initialize alpha and beta

reprobe_whichpara=cat(1,alphamaps,betamap);  % reprobe only the pars I am estimating
parastd=std(para,0,2);%get ensemble spread of parameters


%%%%%%%%%%%%%%%%%%%%% inizialize empty variables

dailyIr_prior_rec=zeros(num_loc,num_ens,num_times);%prior reported infection
dailyIu_prior_rec=zeros(num_loc,num_ens,num_times);%prior unreported infection

obs_var_rec=zeros(num_loc,num_times);
prior_var_rec=zeros(num_loc,num_times);
prior_mean_rec=zeros(num_loc,num_times);
post_var_rec=zeros(num_loc,num_times);
post_mean_rec=zeros(num_loc,num_times);
alpha_rec=zeros(num_loc,num_times);


%initialize poseteriors (ends with rec=counts, ends with post=perc)
S_post=zeros(num_loc,num_times,num_ens);
dailyIr_post_rec=zeros(num_loc,num_ens,num_times);
cumu_dailyIr_post_rec=zeros(num_loc,num_times,num_ens);
dailyIu_post_rec=zeros(num_loc,num_ens,num_times);
cumu_dailyIu_post_rec=zeros(num_loc,num_times,num_ens);


%initialize stavariables for yesterday checkbound, used when t>1
S_yesterday=zeros(num_mp,num_ens);
E_yesterday=zeros(num_mp,num_ens);
Ir_yesterday=zeros(num_mp,num_ens);
Iu_yesterday=zeros(num_mp,num_ens);


%initialize cumulative reported and unreported infections
cumu_dailyIr_post=zeros(num_mp,num_ens);
cumu_dailyIu_post=zeros(num_mp,num_ens);

%save para post
num_para=size(para,1);
para_post=zeros(num_para,num_ens,num_times);%posterior parameters


% Pre-compute location partitioning indices
loc_ranges = cell(length(part)-1, 1);
for i = 1:length(part)-1
    loc_ranges{i} = part(i):part(i+1)-1;
end

% Build location index vector (maps each metapopulation index to location)
location_indices = zeros(num_mp, 1);
for i = 1:length(part)-1
    location_indices(loc_ranges{i}) = i;
end

% Pre-compute passenger connection matrices
num_locs = length(part)-1;
num_connections = length(P);

% Source and destination location indices for each connection
source_locs = zeros(num_connections, 1);
dest_locs = zeros(num_connections, 1);
conn_idx = 1;

for i = 1:length(partp)-1
    passenger_idx_range = partp(i):partp(i+1)-1;
    for p_idx = passenger_idx_range
        j = nlp(p_idx);
        source_locs(conn_idx) = i;
        dest_locs(conn_idx) = j;
        conn_idx = conn_idx + 1;
    end
end

% Store first metapop index for each location (for fast updates)
loc_first_idx = part(1:end-1);


% Continuous background seeding of unreported infectious, Poisson per ensemble
% member: on average 1 Iu per 10 million people per day (a median location
% receives ~0.3 Iu/day), below what flights deliver, so importation through
% the mobility networks is the main introduction route. Applied identically in
% the assimilation and forecast loops.
seed_denom = 1e7;

for t=1:num_times

    Iu = Iu + poissrnd(repmat(C,1,num_ens)./seed_denom);
    dailyIr_prior = zeros(num_mp, num_ens);
    dailyIu_prior = zeros(num_mp, num_ens);

    Pt = P*flight_scale(t);   %daily passengers, reduced for the pandemic

    for k=1:num_ens

        [S(:,k), E(:,k), Ir(:,k), Iu(:,k), dailyIr_temp, dailyIu_temp] = integrate_model(nl, part, C, Cave, S(:,k), E(:,k), Ir(:,k), Iu(:,k), para(:,k), betamap, alphamaps);

        dailyIr_prior(:,k) = dailyIr_temp;
        dailyIu_prior(:,k) = dailyIu_temp;

        if flights == "f"
            % VECTORIZED PASSENGER FLOW CALCULATION

            % Aggregate Ir and Iu by location using accumarray
            Ir_sums = accumarray(location_indices, Ir(:,k), [num_locs, 1]);
            Iu_sums = accumarray(location_indices, Iu(:,k), [num_locs, 1]);

            % Rates for i→j direction
            rates_i_to_j = Pt .* Iu_sums(source_locs) ./ ...
                (population(source_locs) - Ir_sums(source_locs));

            % Rates for j→i direction
            rates_j_to_i = Pt .* Iu_sums(dest_locs) ./ ...
                (population(dest_locs) - Ir_sums(dest_locs));

            % Check for negative rates
            neg_mask_ij = rates_i_to_j < 0;
            neg_mask_ji = rates_j_to_i < 0;

            if any(neg_mask_ij | neg_mask_ji)
                fprintf('NEGATIVE RATES DETECTED at t=%d, k=%d\n', t, k);
                fprintf('Number of negative i→j rates: %d\n', sum(neg_mask_ij));
                fprintf('Number of negative j→i rates: %d\n', sum(neg_mask_ji));

                % Set negative rates to zero
                rates_i_to_j(neg_mask_ij) = 0;
                rates_j_to_i(neg_mask_ji) = 0;
            end

            % Generate all Poisson samples (vectorized)
            rates_i_to_j = poissrnd(rates_i_to_j);
            rates_j_to_i = poissrnd(rates_j_to_i);

            % Compute net flows
            net_deltas = rates_i_to_j - rates_j_to_i;

            % Apply updates using accumarray:
            %B = accumarray(ind,data) sums groups of data by accumulating
            % elements of a vector data according to the groups specified in ind.

            % Changes to Iu for destination locations (gains)
            delta_Iu_dest = accumarray(dest_locs, net_deltas, [num_locs, 1]);
            % Changes to Iu for source locations (losses)
            delta_Iu_src = accumarray(source_locs, -net_deltas, [num_locs, 1]);

            % Apply to first index of each location
            Iu(loc_first_idx, k) = max(Iu(loc_first_idx, k) + delta_Iu_dest, 0);
            Iu(loc_first_idx, k) = max(Iu(loc_first_idx, k) + delta_Iu_src, 0);

            % Same for S (opposite sign)
            S(loc_first_idx, k) = max(S(loc_first_idx, k) - delta_Iu_dest, 0);
            S(loc_first_idx, k) = max(S(loc_first_idx, k) - delta_Iu_src, 0);

            % Update daily tracking
            dailyIu_prior(loc_first_idx, k) = max(dailyIu_prior(loc_first_idx, k) + delta_Iu_dest, 0);
            dailyIu_prior(loc_first_idx, k) = max(dailyIu_prior(loc_first_idx, k) + delta_Iu_src, 0);
        end
    end

    %%%%%% inflate observed
    if inflate_obs == "yes"
        dailyIr_prior=max(0,mean(dailyIr_prior,2)*ones(1,num_ens)+lambda_obs*(dailyIr_prior-mean(dailyIr_prior,2)*ones(1,num_ens)));
    end
    if inflate_sv == "yes"
        dailyIu_prior=mean(dailyIu_prior,2)*ones(1,num_ens)+lambda*(dailyIu_prior-mean(dailyIu_prior,2)*ones(1,num_ens));
        S=mean(S,2)*ones(1,num_ens)+lambda*(S-mean(S,2)*ones(1,num_ens));
        E=mean(E,2)*ones(1,num_ens)+lambda*(E-mean(E,2)*ones(1,num_ens));
        Ir=mean(Ir,2)*ones(1,num_ens)+lambda*(Ir-mean(Ir,2)*ones(1,num_ens));
        Iu=mean(Iu,2)*ones(1,num_ens)+lambda*(Iu-mean(Iu,2)*ones(1,num_ens));
    end

    for i=1:num_loc
        for j=1:num_ens
            dailyIr_prior_rec(i,j,t)=sum(dailyIr_prior(part(i):part(i+1)-1,j));
            dailyIu_prior_rec(i,j,t)=sum(dailyIu_prior(part(i):part(i+1)-1,j));
        end
    end


    %%  EAKF  %%%%%%%%%%%%%%%%%%%%%%%%%%%%%

    % starts to assimilate after the first week
    if t>=7

        obs_ens=dailyIr_prior_rec(:,:,t);
        for l=1:num_loc
            %Get the variance of the ensemble
            obs_var = OEV_case(l,t);
            obs_var_rec(l,t)=obs_var;

            prior_var = var(obs_ens(l,:));
            post_var = prior_var*obs_var/(prior_var+obs_var);

            if prior_var==0 %if degenerate assings low number > zero
                post_var=1e-3;
                prior_var=1e-3;
            end

            prior_mean = mean(obs_ens(l,:));
            post_mean = post_var*(prior_mean/prior_var + obs_case(l,t)/obs_var);


            prior_var_rec(l,t)=prior_var;
            prior_mean_rec(l,t)=prior_mean;
            post_var_rec(l,t)=post_var;
            post_mean_rec(l,t)=post_mean;


            %%%% Compute alpha and adjust distribution to conform to posterior moments
            alpha = (obs_var/(obs_var+prior_var)).^0.5;
            alpha_rec(l,t)=alpha;
            dy = post_mean + alpha*(obs_ens(l,:)-prior_mean)-obs_ens(l,:);

            %Loop over each state variable (connected to location l)
            %adjust related metapopulation
            neighbors=part(l):part(l+1)-1;%metapopulation live in l
            for h=1:length(neighbors)
                j=neighbors(h);
                %S
                temp=S(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                S(j,:)=S(j,:)+dx;
                %E
                temp=E(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                E(j,:)=E(j,:)+dx;
                %Ir
                temp=Ir(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                Ir(j,:)=Ir(j,:)+dx;
                %Iu
                temp=Iu(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                Iu(j,:)=Iu(j,:)+dx;
                %dailyIr
                temp=dailyIr_prior(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                dailyIr_prior(j,:)=round(max(dailyIr_prior(j,:)+dx,0));
                %dailyIu
                temp=dailyIu_prior(j,:);
                A=cov(temp,obs_ens(l,:));
                rr=A(2,1)/prior_var;
                dx=rr*dy;
                dailyIu_prior(j,:)=round(max(dailyIu_prior(j,:)+dx,0));
            end
            %adjust alpha
            temp=para(alphamaps(l),:);
            A=cov(temp,obs_ens(l,:));
            rr=A(2,1)/prior_var;
            dx=rr*dy;
            para(alphamaps(l),:)=para(alphamaps(l),:)+dx;

            %inflation alpha
            if std(para(alphamaps(l),:))<parastd(alphamaps(l))
                para(alphamaps(l),:)=mean(para(alphamaps(l),:),2)*ones(1,num_ens)+lambda*(para(alphamaps(l),:)-mean(para(alphamaps(l),:),2)*ones(1,num_ens));
            end

            %adjust beta
            temp=para(betamap(l),:);
            A=cov(temp,obs_ens(l,:));
            rr=A(2,1)/prior_var;
            dx=rr*dy;
            para(betamap(l),:)=para(betamap(l),:)+dx;

            %inflation beta
            if std(para(betamap(l),:))<parastd(betamap(l))
                para(betamap(l),:)=mean(para(betamap(l),:),2)*ones(1,num_ens)+lambda_beta*(para(betamap(l),:)-mean(para(betamap(l),:),2)*ones(1,num_ens));
            end

        end
    end



    % Daily random walk on beta, so transmission can change over successive
    % waves. Multiplicative (lognormal) so beta stays positive and the step
    % scales with the current value; checkbound_para below re-imposes the
    % bounds. sigma_beta is set in the settings block at the top of the file.
    para(betamap,:) = para(betamap,:) .* exp(sigma_beta*randn(num_loc,num_ens));

    para = checkbound_para(para,paramax,paramin,para_ori,alphamaps,betamap,flact_checkpara);

    %%% reprobing of select parameters and state variables
    if doreprobe=="yes"
        if mod(t,reprobe_t)==0 % for every reprobe_t timesteps

            % randomly pick reprobe_percent ensemble members to resample
            num_reprobe=round(num_ens*reprobe_percent/100);
            reprobeind=randi([1 num_ens],num_reprobe,1);

            for nn=reprobeind' % loop through the sampled members
                para(reprobe_whichpara,nn)= para_ori(reprobe_whichpara,nn);
                if reprobeS=="yes"
                    S(:,nn)=  ceil(randi([5 95],num_mp,1) /100.*C);
                    E(:,nn)=  ceil(randi([0 20],num_mp,1) /100.*C);
                    Ir(:,nn)= ceil(randi([0 20],num_mp,1) /100.*C);
                    Iu(:,nn)= ceil(randi([0 20],num_mp,1) /100.*C);

                end
                [S,E,Ir,Iu]=checkbound_yesterday(S,E,Ir,Iu,C,S_yesterday,E_yesterday,Ir_yesterday,Iu_yesterday,t);

                para = checkbound_para(para,paramax,paramin,para_ori,alphamaps,betamap,flact_checkpara);

            end
        end
    end

    %update posterior Ir and Iu
    dailyIr_post=dailyIr_prior;
    dailyIu_post=dailyIu_prior;

    cumu_dailyIr_post=cumu_dailyIr_post+dailyIr_post;
    cumu_dailyIu_post=cumu_dailyIu_post+dailyIu_post;

    %%%%%%%%%%%%%%%%
    [S,E,Ir,Iu]=checkbound_yesterday(S,E,Ir,Iu,C,S_yesterday,E_yesterday,Ir_yesterday,Iu_yesterday,t);

    %%%%%%% save stavariables for yesterday checkbound
    S_yesterday=S;
    E_yesterday=E;
    Ir_yesterday=Ir;
    Iu_yesterday=Iu;


    %%%%%%% save posterior statevariables

    for i=1:num_loc
        for j=1:num_ens
            S_post(i,t,j)=sum(S(part(i):part(i+1)-1,j))./population(i);
            dailyIr_post_rec(i,j,t)=sum(dailyIr_post(part(i):part(i+1)-1,j)); %real numbers, not percentage
            dailyIu_post_rec(i,j,t)=sum(dailyIu_post(part(i):part(i+1)-1,j));  %real numbers, not percentage
            cumu_dailyIr_post_rec(i,t,j)=sum(cumu_dailyIr_post(part(i):part(i+1)-1,j)); %real numbers, not percentage
            cumu_dailyIu_post_rec(i,t,j)=sum(cumu_dailyIu_post(part(i):part(i+1)-1,j)); %real numbers, not percentage
        end
    end

    para_post(:,:,t)=para;
    % Update and display the progress bar
    fprintf('%s [%s%s] %d/%d %.2f%%\r', nickname, repmat('|', 1, round(t/num_times*20)), repmat('-', 1, 20-round(t/num_times*20)),t, num_times, t/num_times*100);

    %% FORECAST

    if any(t == week_starts_days)
        fprintf('\n\n')
        tic

        forecast_num = forecast_num +1;
        fprintf('%s FORECASTING %d/%d at t = %d in: ...\n', nickname, forecast_num,length(week_starts_days),t);
        week = forecast_weeks(forecast_num);

        fore_dailyIr = zeros(num_loc,num_times,num_ens);

        fdailyIr = zeros(num_mp, num_ens);
        fdailyIu = zeros(num_mp, num_ens);
        fS = S;
        fE = E;
        fIr = Ir;
        fIu = Iu;

        % Parameters keep drifting during the forecast with the same beta
        % random walk. fpara is a working copy so the filter's own para is
        % left untouched for the next assimilation day.
        fpara = para;

        % add true smothed dailyIr (obs_case) value to the days before the forecast
        % 1. Reshape truth to [num_loc, 1, t]
        % 2. Explicitly repmat (replicate) it to [num_loc, num_ens, t]
        % This forces the right-hand side to be [96, 200, 7], matching the left.
        fore_dailyIr(:,1:t,:) = repmat(reshape(obs_case(:, 1:t), [num_loc, t, 1]), [1, 1, num_ens]);

        % The air-travel factor is frozen at the day the forecast is issued: a
        % forecast must not see traffic reported months after it was made.
        fPt = P*flight_scale(t);

        for tt=(t+1):num_times % start the forcast from the day after t

            % same background seeding and beta random walk as the
            % assimilation loop, so filter and forecast run the identical
            % process model
            fIu = fIu + poissrnd(repmat(C,1,num_ens)./seed_denom);
            fpara(betamap,:) = fpara(betamap,:) .* exp(sigma_beta*randn(num_loc,num_ens));
            fpara = checkbound_para(fpara,paramax,paramin,para_ori,alphamaps,betamap,flact_checkpara);

            for k=1:num_ens

                [fS(:,k), fE(:,k), fIr(:,k), fIu(:,k), fdailyIr(:,k), fdailyIu(:,k)] = integrate_model(nl, part, C, Cave, fS(:,k), fE(:,k), fIr(:,k), fIu(:,k), fpara(:,k), betamap, alphamaps);

                if flights == "f"
                    % VECTORIZED PASSENGER FLOW CALCULATION

                    % Aggregate Ir and Iu by location using accumarray
                    Ir_sums = accumarray(location_indices, fIr(:,k), [num_locs, 1]);
                    Iu_sums = accumarray(location_indices, fIu(:,k), [num_locs, 1]);

                    % Rates for i→j direction
                    rates_i_to_j = fPt .* Iu_sums(source_locs) ./ ...
                        (population(source_locs) - Ir_sums(source_locs));

                    % Rates for j→i direction
                    rates_j_to_i = fPt .* Iu_sums(dest_locs) ./ ...
                        (population(dest_locs) - Ir_sums(dest_locs));

                    % Check for negative rates
                    neg_mask_ij = rates_i_to_j < 0;
                    neg_mask_ji = rates_j_to_i < 0;

                    if any(neg_mask_ij | neg_mask_ji)
                        fprintf('NEGATIVE RATES DETECTED at tt=%d, k=%d\n', tt, k);
                        fprintf('Number of negative i→j rates: %d\n', sum(neg_mask_ij));
                        fprintf('Number of negative j→i rates: %d\n', sum(neg_mask_ji));

                        % Set negative rates to zero
                        rates_i_to_j(neg_mask_ij) = 0;
                        rates_j_to_i(neg_mask_ji) = 0;
                    end


                    % Generate all Poisson samples (vectorized)
                    rates_i_to_j = poissrnd(rates_i_to_j);
                    rates_j_to_i = poissrnd(rates_j_to_i);

                    % Compute net flows
                    net_deltas = rates_i_to_j - rates_j_to_i;

                    % Apply updates using accumarray:
                    %B = accumarray(ind,data) sums groups of data by accumulating
                    % elements of a vector data according to the groups specified in ind.

                    % Changes to Iu for destination locations (gains)
                    delta_Iu_dest = accumarray(dest_locs, net_deltas, [num_locs, 1]);
                    % Changes to Iu for source locations (losses)
                    delta_Iu_src = accumarray(source_locs, -net_deltas, [num_locs, 1]);

                    % Apply to first index of each location
                    fIu(loc_first_idx, k) = max(fIu(loc_first_idx, k) + delta_Iu_dest, 0);
                    fIu(loc_first_idx, k) = max(fIu(loc_first_idx, k) + delta_Iu_src, 0);

                    % Same for S (opposite sign)
                    fS(loc_first_idx, k) = max(fS(loc_first_idx, k) - delta_Iu_dest, 0);
                    fS(loc_first_idx, k) = max(fS(loc_first_idx, k) - delta_Iu_src, 0);

                    % Update daily tracking
                    fdailyIu(loc_first_idx, k) = max(fdailyIu(loc_first_idx, k) + delta_Iu_dest, 0);
                    fdailyIu(loc_first_idx, k) = max(fdailyIu(loc_first_idx, k) + delta_Iu_src, 0);
                end
            end

            % Store the forecast results for the current time step
            for i = 1:num_loc
                idx_range = part(i):part(i+1)-1;
                fore_dailyIr(i,tt,:) = sum(fdailyIr(idx_range,:), 1);
            end
        end
        % Finalize the forecast structure for the current week
        forecast_struct(forecast_num).nickname = nickname;
        forecast_struct(forecast_num).week_counter = week;
        forecast_struct(forecast_num).start_day = t;
        forecast_struct(forecast_num).truth_id = truth_id;

        % Write this week's ensemble block out and drop it. Indexing the last
        % dimension grows the stored array a block at a time; MATLAB requires
        % the leading subscripts to be spelled out for a partial matfile write.
        ens_mat.fore_dailyIr(1:num_loc, 1:num_times, 1:num_ens, forecast_num) ...
            = uint32(fore_dailyIr);
        fore_dailyIr = [];   %#ok<NASGU> % freed before the next week allocates


        elapsed_sec=toc;
        fprintf('%.2f seconds\n\n', round(elapsed_sec));
    end

end
fprintf('\n')
%calculate means
dailyIr_prior_rec_mean = squeeze(mean(dailyIr_prior_rec,2));
dailyIu_prior_rec_mean = squeeze(mean(dailyIu_prior_rec,2));
dailyIr_post_rec_mean = squeeze(mean(dailyIr_post_rec,2));
dailyIu_post_rec_mean = squeeze(mean(dailyIu_post_rec,2));
cumu_dailyIr_post_rec_mean=squeeze(mean(cumu_dailyIr_post_rec,3));
cumu_dailyIu_post_rec_mean=squeeze(mean(cumu_dailyIu_post_rec,3));


cumu_dailyIr_post_mean=cumu_dailyIr_post_rec_mean./population;
cumu_dailyIu_post_mean=cumu_dailyIu_post_rec_mean./population;

% saving big vars as int16, unit32 or single to save space
%delta_all_rec = int16(delta_all_rec);
dailyIr_post_rec = uint32(dailyIr_post_rec);
S_post = single(S_post);
dailyIr_prior_rec = uint32(dailyIr_prior_rec);

%clear big vars we don't need to save:
clear Iu Iu_yesterday cumu_dailyIr_post Ir_yesterday dailyIu_prior cumu_dailyIu_post ...
    S Ir S_yesterday dailyIu_post E E_yesterday dailyIr_prior dailyIr_post para para_ori ...
    fS fE fIu fIr fdailyIr fdailyIu fore_dailyIr fore_dailyIu fore_S fpara

% full ensembles whose per-location means are kept above
clear dailyIu_prior_rec dailyIu_post_rec cumu_dailyIr_post_rec cumu_dailyIu_post_rec ...
    rand_vals dailyincidence_real

% machine-specific paths don't belong in the saved run file
clear paths

% The matfile handle holds an open file; saving it would serialise a broken
% object and leave the companion locked. Closing it here also flushes the last
% forecast block to disk before the run file is written, so the pair is never
% observed half-finished.
clear ens_mat
%saving all remaning vars
save(all_file_name, '-v7.3')
