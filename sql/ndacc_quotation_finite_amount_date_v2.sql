-- Applied and verified on 2026-12-05; quotation validation only.
ALTER TABLE public.ndacc_quotation_draft_items_v1 ADD CONSTRAINT quote_item_finite_amount_v2 CHECK (unit_price::text NOT IN ('NaN','Infinity','-Infinity') AND unit_discount::text NOT IN ('NaN','Infinity','-Infinity') AND unit_price <= 999999.99);
ALTER TABLE public.ndacc_quotation_drafts_v1 ADD CONSTRAINT quote_header_finite_date_v2 CHECK (isfinite(quote_date));
