SELECT pg_advisory_xact_lock(1591017);
LOCK TABLE public.nd_pro_beta_customers, public.nd_pro_beta_customer_profiles IN SHARE ROW EXCLUSIVE MODE;

CREATE TEMP TABLE member_code_plan ON COMMIT DROP AS
WITH customers AS (
 SELECT c.id, coalesce(substring(upper(trim(c.full_name)) from '^([A-Z])'),'M') prefix, p.member_code
 FROM public.nd_pro_beta_customers c LEFT JOIN public.nd_pro_beta_customer_profiles p ON p.customer_id=c.id
), needs AS (
 SELECT *, row_number() OVER (PARTITION BY prefix ORDER BY id) seq FROM customers
 WHERE member_code IS NULL OR member_code !~ ('^'||prefix||'[0-9]{4}$')
), reserved AS (
 SELECT upper(trim(code)) code FROM public.ndacc_reserved_member_codes
 UNION SELECT upper(trim(member_code)) FROM public.nd_pro_beta_member_master
 UNION SELECT upper(trim(member_code)) FROM public.nd_pro_beta_customer_profiles
 UNION SELECT substring(upper(full_name) from '[(]([A-Z][0-9]{4,})[)][[:space:]]*$') FROM public.nd_pro_beta_customers
), free AS (
 SELECT prefix, code, row_number() OVER (PARTITION BY prefix ORDER BY n) seq
 FROM (SELECT DISTINCT prefix FROM needs) p CROSS JOIN generate_series(1,9999) n
 CROSS JOIN LATERAL (SELECT prefix||lpad(n::text,4,'0') code) v
 WHERE NOT EXISTS(SELECT FROM reserved r WHERE r.code=v.code)
)
SELECT needs.id, needs.member_code old_code, free.code FROM needs LEFT JOIN free USING(prefix,seq);
ALTER TABLE member_code_plan ALTER COLUMN code SET NOT NULL;
INSERT INTO public.ndacc_reserved_member_codes(code,owner_customer)
 SELECT DISTINCT ON (upper(trim(old_code))) upper(trim(old_code)),id FROM member_code_plan WHERE nullif(trim(old_code),'') IS NOT NULL ORDER BY upper(trim(old_code)),id
 ON CONFLICT DO NOTHING;
INSERT INTO public.ndacc_reserved_member_codes(code,owner_customer) SELECT code,id FROM member_code_plan;
INSERT INTO public.nd_pro_beta_customer_profiles(customer_id,member_code)
 SELECT id,code FROM member_code_plan ON CONFLICT(customer_id) DO UPDATE SET member_code=excluded.member_code;

CREATE OR REPLACE FUNCTION public.nd159_assign_internal(p_customer_id text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE customer public.nd_pro_beta_customers%ROWTYPE; prefix text; assigned text;
BEGIN
 PERFORM pg_catalog.pg_advisory_xact_lock(1591017);
 SELECT * INTO STRICT customer FROM public.nd_pro_beta_customers WHERE id::text=p_customer_id;
 SELECT member_code INTO assigned FROM public.nd_pro_beta_customer_profiles WHERE customer_id=customer.id;
 IF assigned IS NOT NULL THEN RETURN assigned; END IF;
 prefix:=coalesce(substring(upper(trim(customer.full_name)) from '^([A-Z])'),'M');
 WITH reserved(code) AS (
  SELECT upper(trim(r.code)) FROM public.ndacc_reserved_member_codes r
  UNION SELECT upper(trim(member_code)) FROM public.nd_pro_beta_member_master
  UNION SELECT upper(trim(member_code)) FROM public.nd_pro_beta_customer_profiles
  UNION SELECT substring(upper(full_name) from '[(]([A-Z][0-9]{4,})[)][[:space:]]*$') FROM public.nd_pro_beta_customers
 )
 SELECT candidate INTO assigned FROM generate_series(1,9999) n
 CROSS JOIN LATERAL (SELECT prefix||lpad(n::text,4,'0') candidate) v
 WHERE NOT EXISTS(SELECT FROM reserved WHERE code=candidate) ORDER BY n LIMIT 1;
 IF assigned IS NULL THEN RAISE EXCEPTION '会员编号已用完 (%)',prefix; END IF;
 INSERT INTO public.ndacc_reserved_member_codes(code,owner_customer) VALUES(assigned,customer.id);
 INSERT INTO public.nd_pro_beta_customer_profiles(customer_id,member_code) VALUES(customer.id,assigned)
 ON CONFLICT(customer_id) DO UPDATE SET member_code=excluded.member_code;
 RETURN assigned;
END $$;
