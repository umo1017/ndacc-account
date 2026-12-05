-- Candidate for review only; do not apply until the authorized role tests pass.
-- Report dates use the branch's configured business cutoff, not the first appointment.
BEGIN;
CREATE OR REPLACE FUNCTION public.ndacc_report_day_window_v1(p_branch text,p_business_date date)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE b public.nd_pro_beta_branch_hours_v165%ROWTYPE;
BEGIN
 IF NOT nd_page_access_private.valid_requester(p_branch) THEN
   RAISE EXCEPTION 'Access denied' USING ERRCODE='42501';
 END IF;
 IF p_business_date IS NULL OR NOT pg_catalog.isfinite(p_business_date) THEN
   RAISE EXCEPTION 'Invalid business date' USING ERRCODE='22023';
 END IF;
 SELECT * INTO STRICT b FROM public.nd_pro_beta_branch_hours_v165 WHERE branch=p_branch;
 RETURN pg_catalog.jsonb_build_object(
   'branch',p_branch,'business_date',p_business_date,
   'window_start',(p_business_date+b.business_cutoff) AT TIME ZONE b.timezone_name,
   'window_end',(p_business_date+1+b.business_cutoff) AT TIME ZONE b.timezone_name
 );
END
$fn$;
REVOKE ALL ON FUNCTION public.ndacc_report_day_window_v1(text,date) FROM PUBLIC, anon, ndstaff_user;
GRANT EXECUTE ON FUNCTION public.ndacc_report_day_window_v1(text,date) TO authenticated;
NOTIFY pgrst, 'reload schema';
COMMIT;
