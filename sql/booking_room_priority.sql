CREATE TABLE IF NOT EXISTS public.nd_calendar_issue_notes (
 branch text NOT NULL, note_date date NOT NULL, slot text NOT NULL,
 note text NOT NULL, duration integer NOT NULL, status text NOT NULL CHECK(status IN ('incomplete','complete')),
 updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(branch,note_date,slot)
);
ALTER TABLE public.nd_calendar_issue_notes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.nd_calendar_issue_notes FROM PUBLIC,anon;
GRANT SELECT,INSERT,UPDATE ON public.nd_calendar_issue_notes TO authenticated;
CREATE POLICY calendar_issue_manager ON public.nd_calendar_issue_notes TO authenticated USING(public.nd_pro_beta_is_umo()) WITH CHECK(public.nd_pro_beta_is_umo());
ALTER TABLE public.nd_pro_beta_rooms ADD COLUMN IF NOT EXISTS capacity integer NOT NULL DEFAULT 1 CHECK (capacity > 0);
ALTER TABLE public.nd_pro_beta_rooms ADD COLUMN IF NOT EXISTS shared_foot boolean NOT NULL DEFAULT false;
ALTER TABLE public.nd_pro_beta_rooms ADD COLUMN IF NOT EXISTS shared_beds boolean NOT NULL DEFAULT false;
ALTER TABLE public.nd_pro_beta_appointments ADD COLUMN IF NOT EXISTS seat_number integer, ADD COLUMN IF NOT EXISTS extra_seats integer[] NOT NULL DEFAULT ARRAY[]::integer[];
UPDATE public.nd_pro_beta_rooms SET shared_foot=true,capacity=4 WHERE trim(room_name) IN ('按脚区','按摩脚区','脚底区','足疗区','安角区');
CREATE OR REPLACE FUNCTION public.nd_room_peak(p_room uuid,p_start timestamptz,p_end timestamptz,p_exclude uuid)
RETURNS integer LANGUAGE sql STABLE SET search_path='' AS $$
 WITH slots AS (
  SELECT greatest(starts_at,p_start) t,ends_at,1+cardinality(extra_seats) weight FROM public.nd_pro_beta_appointments
  WHERE room_id=p_room AND id IS DISTINCT FROM p_exclude AND status NOT IN ('cancelled','no_show')
   AND starts_at<p_end AND ends_at>p_start
 ), events AS (
  SELECT t,weight AS delta FROM slots UNION ALL SELECT ends_at,-weight FROM slots
 ), counts AS (SELECT sum(sum(delta)) OVER (ORDER BY t) n FROM events GROUP BY t)
 SELECT coalesce(max(n),0)::integer FROM counts
$$;
ALTER TABLE public.nd_pro_beta_appointments ADD COLUMN IF NOT EXISTS room_party_id uuid;
CREATE OR REPLACE FUNCTION public.nd_pro_beta_booking_conflict_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
    v_appointment record;
BEGIN
    -- Serialize booking writes to avoid concurrent conflicts.
    PERFORM pg_catalog.pg_advisory_xact_lock(
        20261105,
        1001
    );

    -- Check therapist assignments.
    IF TG_TABLE_NAME =
       'nd_pro_beta_appointment_staff' THEN

        SELECT
            a.id,
            a.branch,
            a.starts_at,
            a.ends_at,
            a.status
        INTO v_appointment
        FROM public.nd_pro_beta_appointments a
        WHERE a.id = NEW.appointment_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION
                'Appointment not found';
        END IF;

        IF lower(coalesce(v_appointment.status, ''))
           NOT IN ('cancelled', 'no_show') THEN

            IF EXISTS (select 1 from public.ndacc_staff_rest_periods rp where rp.employee_id=NEW.employee_id and rp.start_at<v_appointment.ends_at and rp.end_at>v_appointment.starts_at) THEN RAISE EXCEPTION 'Appointment overlaps staff rest'; END IF;
            IF EXISTS (
                SELECT 1
                FROM public.nd_pro_beta_appointment_staff x
                JOIN public.nd_pro_beta_appointments a
                  ON a.id = x.appointment_id
                WHERE x.employee_id = NEW.employee_id
                  AND a.id <> NEW.appointment_id
                  AND lower(coalesce(a.status, ''))
                      NOT IN ('cancelled', 'no_show')
                  AND a.starts_at < v_appointment.ends_at
                  AND a.ends_at > v_appointment.starts_at
            ) THEN
                RAISE EXCEPTION
                    'Therapist already booked for this time';
            END IF;

        END IF;

        RETURN NEW;
    END IF;

    -- Validate appointment time.
    IF NEW.ends_at <= NEW.starts_at THEN
        RAISE EXCEPTION
            'Appointment end time must be after start time';
    END IF;

    -- Cancelled and no-show appointments release slots.
    IF lower(coalesce(NEW.status, ''))
       IN ('cancelled', 'no_show') THEN
        RETURN NEW;
    END IF;

    if TG_OP='INSERT' or NEW.starts_at is distinct from OLD.starts_at or NEW.ends_at is distinct from OLD.ends_at or OLD.status in ('cancelled','no_show') then
 if exists(select 1 from public.nd_pro_beta_appointment_staff s join public.ndacc_staff_rest_periods r on r.employee_id=s.employee_id where s.appointment_id=NEW.id and r.start_at<NEW.ends_at and r.end_at>NEW.starts_at) then raise exception 'Appointment overlaps staff rest';end if;end if;
 -- Check room availability.
    IF NEW.room_id IS NOT NULL THEN

        IF NOT EXISTS (
            SELECT 1
            FROM public.nd_pro_beta_rooms r
            WHERE r.id = NEW.room_id
              AND r.branch = NEW.branch
              AND r.is_active IS TRUE
        ) THEN
            RAISE EXCEPTION
                'Room unavailable for this branch';
        END IF;

        IF EXISTS (
            SELECT 1
            FROM public.nd_pro_beta_appointments a
            WHERE a.id <> NEW.id
              AND a.room_id = NEW.room_id
              AND NOT (SELECT shared_foot OR shared_beds FROM public.nd_pro_beta_rooms WHERE id=NEW.room_id)
              AND (NEW.room_party_id IS NULL OR a.room_party_id IS DISTINCT FROM NEW.room_party_id)
              AND lower(coalesce(a.status, ''))
                  NOT IN ('cancelled', 'no_show')
              AND a.starts_at < NEW.ends_at
              AND a.ends_at > NEW.starts_at
        ) THEN
            RAISE EXCEPTION
                'Room already booked for this time';
        END IF;

    END IF;

    IF NEW.room_id IS NOT NULL AND public.nd_room_peak(NEW.room_id,NEW.starts_at,NEW.ends_at,NEW.id) >= (SELECT capacity FROM public.nd_pro_beta_rooms WHERE id=NEW.room_id) THEN
      RAISE EXCEPTION 'Room capacity exceeded';
    END IF;
    -- Check therapists when appointment time changes.
    IF EXISTS (
        SELECT 1
        FROM public.nd_pro_beta_appointment_staff own_staff
        JOIN public.nd_pro_beta_appointment_staff other_staff
          ON other_staff.employee_id = own_staff.employee_id
         AND other_staff.appointment_id <> NEW.id
        JOIN public.nd_pro_beta_appointments other_booking
          ON other_booking.id = other_staff.appointment_id
        WHERE own_staff.appointment_id = NEW.id
          AND lower(coalesce(other_booking.status, ''))
              NOT IN ('cancelled', 'no_show')
          AND other_booking.starts_at < NEW.ends_at
          AND other_booking.ends_at > NEW.starts_at
    ) THEN
        RAISE EXCEPTION
            'Therapist already booked for this time';
    END IF;

    RETURN NEW;
END;
$function$;
CREATE OR REPLACE FUNCTION public.nd_pro_beta_room_check(p_room_id uuid, p_branch text, p_start timestamp with time zone, p_end timestamp with time zone, p_exclude uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN

  IF NOT public.nd_pro_beta_is_umo() THEN
    RAISE EXCEPTION 'UMO access required';
  END IF;

  IF p_room_id IS NULL THEN
    RETURN;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.nd_pro_beta_rooms r
    WHERE r.id = p_room_id
      AND r.branch = p_branch
      AND r.is_active IS TRUE
  ) THEN
    RAISE EXCEPTION
      'Room is unavailable for this branch';
  END IF;

  IF (SELECT shared_foot OR shared_beds FROM public.nd_pro_beta_rooms WHERE id=p_room_id) THEN
    IF public.nd_room_peak(p_room_id,p_start,p_end,p_exclude)>=(SELECT capacity FROM public.nd_pro_beta_rooms WHERE id=p_room_id) THEN
      RAISE EXCEPTION 'Foot area is full';
    END IF;
    RETURN;
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.nd_pro_beta_appointments a
    WHERE a.room_id = p_room_id
      AND a.id IS DISTINCT FROM p_exclude
      AND (a.room_party_id IS NULL OR a.room_party_id IS DISTINCT FROM (SELECT own.room_party_id FROM public.nd_pro_beta_appointments own WHERE own.id=p_exclude))
      AND a.status NOT IN (
        'cancelled',
        'no_show'
      )
      AND a.starts_at < p_end
      AND a.ends_at > p_start
  ) THEN
    RAISE EXCEPTION
      'Room already booked for that time';
  END IF;

END;
$function$;
CREATE OR REPLACE FUNCTION public.nd_pro_beta_create_manual_with_auto_reassignment(p_booking jsonb, p_guests jsonb, p_notes text, p_booking_employee_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE b text; cid uuid; st timestamptz; en timestamptz; rid uuid; assigned_room uuid; party_room uuid; party_id uuid:=gen_random_uuid(); party_end timestamptz; g jsonb; mode_auto boolean; eid bigint; allids bigint[]; dur integer; svc text; aid uuid; ids uuid[]:='{}'; moves jsonb:='[]'; old record; replacement bigint; oldgender text; pref jsonb; simple boolean; credit numeric; verified boolean; req jsonb;
BEGIN
 IF NOT coalesce(public.nd_pro_beta_is_umo(),false) THEN RAISE EXCEPTION 'UMO only'; END IF;
 b:=p_booking->>'p_branch'; cid:=(p_booking->>'p_customer_id')::uuid; st:=(p_booking->>'p_starts_at')::timestamptz; rid:=nullif(p_booking->>'p_room_id','')::uuid; mode_auto:=coalesce((p_booking->>'auto_mode')::boolean,false);
 IF b IS NULL OR b NOT IN ('Eco Botanic','Nusa Bestari') OR cid IS NULL OR st IS NULL OR jsonb_typeof(p_guests) IS DISTINCT FROM 'array' OR jsonb_array_length(p_guests) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'Invalid booking group'; END IF;
 SELECT array_agg((x->>'employee_id')::bigint) INTO allids FROM jsonb_array_elements(p_guests) x;
 IF array_position(allids,NULL) IS NOT NULL OR (SELECT count(DISTINCT x) FROM unnest(allids) x)<>cardinality(allids) THEN RAISE EXCEPTION 'Choose different therapists'; END IF;
 IF cardinality(allids)>1 AND rid IS NOT NULL AND NOT EXISTS(SELECT FROM public.nd_pro_beta_rooms WHERE id=rid AND (shared_foot OR shared_beds)) THEN RAISE EXCEPTION 'Group room allocation must be selected separately'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(764311,1); PERFORM pg_catalog.pg_advisory_xact_lock(20261105,1001);
 LOCK TABLE public.nd_pro_beta_orders IN SHARE ROW EXCLUSIVE MODE;
 IF NOT EXISTS (SELECT 1 FROM public.nd_pro_beta_customers WHERE id=cid) THEN RAISE EXCEPTION 'Customer not found'; END IF;
 SELECT payload INTO pref FROM public.nd_pro_beta_auto_preferences WHERE scope='customer' AND entity_id=cid::text;
 FOR g IN SELECT value FROM jsonb_array_elements(p_guests) LOOP
  eid:=(g->>'employee_id')::bigint; dur:=(g->>'duration_minutes')::integer; svc:=trim(g->>'service_name');
  IF dur IS NULL OR dur NOT BETWEEN 5 AND 720 OR svc IS NULL OR svc='' THEN RAISE EXCEPTION 'Invalid service or duration'; END IF;
  en:=st+make_interval(mins=>dur);
  IF mode_auto AND NOT public.nd_auto_candidate_ok(eid,b,st,en,svc,g->>'gender',cid,NULL) THEN RAISE EXCEPTION 'AUTO staff configuration or availability not confirmed'; END IF;
  IF NOT mode_auto THEN
   FOR old IN SELECT a.*,m.requirements,m.rotation_credit,m.refunded_credit,m.assignment_mode,m.auto_enabled,m.reassignment_verified,m.needs_reassignment FROM public.nd_pro_beta_appointments a JOIN public.nd_pro_beta_appointment_staff s ON s.appointment_id=a.id LEFT JOIN public.nd_pro_beta_auto_assignment_meta m ON m.appointment_id=a.id::text WHERE s.employee_id=eid AND a.status NOT IN ('cancelled','no_show') AND a.starts_at<en AND a.ends_at>st ORDER BY a.starts_at,a.id FOR UPDATE OF a LOOP
    IF old.branch IS DISTINCT FROM b OR old.starts_at<=now() OR nullif(trim(coalesce(old.notes,'')),'') IS NOT NULL OR old.status NOT IN ('confirmed','booked','pending') OR old.assignment_mode IS DISTINCT FROM 'auto' OR old.auto_enabled IS DISTINCT FROM true OR old.reassignment_verified IS DISTINCT FROM true OR old.needs_reassignment IS DISTINCT FROM false OR old.refunded_credit<>0 OR old.requirements->>'policy' IS DISTINCT FROM 'simple_gender_v1' OR (SELECT count(*) FROM public.nd_pro_beta_appointment_staff WHERE appointment_id=old.id)<>1 OR EXISTS (SELECT 1 FROM public.nd_pro_beta_orders WHERE appointment_id=old.id) THEN RAISE EXCEPTION 'Conflicting booking is protected; choose another therapist'; END IF;
    -- Recheck current customer preferences; complex requests are never automatically moved.
    IF EXISTS (SELECT 1 FROM public.nd_pro_beta_auto_preferences p WHERE p.scope='customer' AND p.entity_id=old.customer_id::text AND (coalesce(p.payload->'fixed','[]'::jsonb)<>'[]'::jsonb OR coalesce(p.payload->'fixedPriority','[]'::jsonb)<>'[]'::jsonb OR coalesce(p.payload->'traits','[]'::jsonb)<>'[]'::jsonb)) THEN RAISE EXCEPTION 'Customer preferences require manual review'; END IF;
    oldgender:=old.requirements->>'gender'; IF oldgender IS NULL OR oldgender NOT IN ('male','female') THEN RAISE EXCEPTION 'Missing verified gender'; END IF; replacement:=NULL;
    SELECT e.id INTO replacement FROM public.employees e WHERE NOT(e.id=ANY(allids)) AND public.nd_auto_candidate_ok(e.id,b,old.starts_at,old.ends_at,old.service_name,oldgender,old.customer_id,old.id) ORDER BY (SELECT coalesce(sum(extract(epoch FROM(a.ends_at-a.starts_at))/60),0) FROM public.nd_pro_beta_appointment_staff s JOIN public.nd_pro_beta_appointments a ON a.id=s.appointment_id WHERE s.employee_id=e.id AND a.branch=b AND public.nd_pro_beta_business_date_v165(b,a.starts_at)=public.nd_pro_beta_business_date_v165(b,old.starts_at) AND a.status NOT IN ('cancelled','no_show')),e.id LIMIT 1;
    IF replacement IS NULL THEN RAISE EXCEPTION 'No eligible AUTO replacement; all changes rolled back'; END IF;
    UPDATE public.nd_pro_beta_appointment_staff SET employee_id=replacement WHERE appointment_id=old.id AND employee_id=eid;
    UPDATE public.nd_pro_beta_auto_assignment_meta SET last_evaluated_at=now(),updated_at=now() WHERE appointment_id=old.id::text;
    INSERT INTO public.nd_pro_beta_auto_assignment_history(appointment_id,branch,previous_employee_id,new_employee_id,change_reason,old_rotation_score,new_rotation_score,changed_by) VALUES(old.id::text,b,eid::text,replacement::text,'manual_priority_reassignment',old.rotation_credit,old.rotation_credit,auth.uid());
    moves:=moves||jsonb_build_array(jsonb_build_object('appointment_id',old.id,'old_employee_id',eid,'new_employee_id',replacement));
   END LOOP;
  END IF;
 END LOOP;
 IF mode_auto AND rid IS NULL THEN
  SELECT st+make_interval(mins=>max((guest->>'duration_minutes')::int)) INTO party_end FROM jsonb_array_elements(p_guests) guest;
  SELECT r.id INTO party_room FROM public.nd_pro_beta_rooms r
  WHERE r.branch=b AND r.is_active AND NOT r.shared_foot AND r.capacity>=cardinality(allids)
   AND NOT EXISTS (SELECT FROM public.nd_pro_beta_appointments a WHERE a.room_id=r.id AND a.status NOT IN ('cancelled','no_show') AND a.starts_at<party_end AND a.ends_at>st)
  ORDER BY r.capacity,r.sort_order NULLS LAST,r.room_name,r.id LIMIT 1 FOR UPDATE OF r;
 END IF;
 FOR g IN SELECT value FROM jsonb_array_elements(p_guests) LOOP
  eid:=(g->>'employee_id')::bigint; dur:=(g->>'duration_minutes')::integer; svc:=trim(g->>'service_name'); en:=st+make_interval(mins=>dur);
  assigned_room := CASE WHEN g->>'skip_seat'='true' THEN NULL ELSE rid END;
  IF mode_auto AND rid IS NULL AND svc ~* '(脚底|腳底|足底|足疗|足療|按脚|foot|reflexology)' AND svc !~* '(全身|身体|身體|精油|中泰|body|shoulder)' THEN
   SELECT r.id INTO assigned_room FROM public.nd_pro_beta_rooms r WHERE r.branch=b AND r.is_active AND r.shared_foot AND public.nd_room_peak(r.id,st,en,NULL)<r.capacity
   ORDER BY r.sort_order NULLS LAST,r.room_name,r.id LIMIT 1 FOR UPDATE OF r;
  END IF;
  IF mode_auto AND assigned_room IS NULL AND party_room IS NULL THEN
   SELECT r.id INTO assigned_room FROM public.nd_pro_beta_rooms r WHERE r.branch=b AND r.is_active AND r.shared_beds
    AND public.nd_room_peak(r.id,st,en,NULL)<r.capacity
    AND NOT EXISTS(SELECT FROM public.nd_pro_beta_rooms small WHERE small.branch=b AND small.is_active AND small.capacity=1 AND NOT small.shared_foot AND public.nd_room_peak(small.id,st,en,NULL)=0)
    ORDER BY r.sort_order NULLS LAST,r.room_name,r.id LIMIT 1 FOR UPDATE OF r;
  END IF;
  IF mode_auto AND assigned_room IS NULL AND party_room IS NULL THEN
   SELECT r.id INTO assigned_room FROM public.nd_pro_beta_rooms r
   WHERE r.branch=b AND r.is_active IS TRUE AND NOT r.shared_foot AND NOT EXISTS (
    SELECT 1 FROM public.nd_pro_beta_appointments a WHERE a.room_id=r.id AND a.status NOT IN ('cancelled','no_show') AND a.starts_at<en AND a.ends_at>st
   ) ORDER BY r.capacity,r.sort_order NULLS LAST,r.room_name,r.id LIMIT 1 FOR UPDATE OF r;
  END IF;
  aid:=public.nd_pro_beta_create_booking_with_room(cid,b,st,en,svc,ARRAY[eid],assigned_room);
  IF rid IS NOT NULL AND g->>'seat_number' IS NOT NULL THEN
   UPDATE public.nd_pro_beta_appointments SET seat_number=(g->>'seat_number')::int,extra_seats=ARRAY(SELECT jsonb_array_elements_text(g->'extra_seats')::int) WHERE id=aid;
  END IF;
  IF party_room IS NOT NULL AND assigned_room IS NULL THEN
   UPDATE public.nd_pro_beta_appointments SET room_party_id=party_id,room_id=party_room WHERE id=aid;
  END IF;
  UPDATE public.nd_pro_beta_appointments SET notes=coalesce(p_notes,''),updated_at=now() WHERE id=aid;
  IF p_booking_employee_id IS NOT NULL THEN INSERT INTO public.nd_pro_beta_booking_staff_meta(appointment_id,booking_employee_ids) VALUES(aid::text,ARRAY[p_booking_employee_id]); END IF;
  IF mode_auto THEN
   SELECT CASE WHEN p.payload->'credits'->svc='1.5'::jsonb THEN 1.5 ELSE 1 END INTO credit FROM public.nd_pro_beta_auto_preferences p WHERE p.scope='customer' AND p.entity_id='__global_special_credits__'; credit:=CASE WHEN g->>'rotation_credit' IN ('0','1','1.5') THEN (g->>'rotation_credit')::numeric ELSE coalesce(credit,1) END;
   simple:=coalesce(g->'traits','[]'::jsonb)='[]'::jsonb AND coalesce(pref->'fixed','[]'::jsonb)='[]'::jsonb AND coalesce(pref->'fixedPriority','[]'::jsonb)='[]'::jsonb AND coalesce(pref->'traits','[]'::jsonb)='[]'::jsonb;
   -- Nonempty free-text notes may contain a special request, so keep them protected.
   verified:=simple AND cardinality(allids)=1 AND nullif(trim(coalesce(p_notes,'')),'') IS NULL;
   req:=jsonb_build_object('policy',CASE WHEN verified THEN 'simple_gender_v1' ELSE 'manual_review' END,'gender',g->>'gender','traits',coalesce(g->'traits','[]'::jsonb));
   INSERT INTO public.nd_pro_beta_auto_assignment_meta(appointment_id,branch,assignment_mode,auto_enabled,needs_reassignment,rotation_credit,requirements,reassignment_verified) VALUES(aid::text,b,'auto',true,false,credit,req,verified);
  END IF;
  ids:=array_append(ids,aid);
 END LOOP;
 RETURN jsonb_build_object('success',true,'appointment_ids',ids,'reassignments',moves);
END; $function$;


CREATE OR REPLACE FUNCTION public.nd_booking_update_seat(p_appointment_id uuid,p_branch text,p_starts_at timestamptz,p_ends_at timestamptz,p_service_name text,p_employee_ids bigint[],p_room_id uuid,p_seat integer,p_extra integer[] DEFAULT ARRAY[]::integer[])
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path='' AS $$
BEGIN
 PERFORM public.nd_pro_beta_update_booking_with_room(p_appointment_id,p_branch,p_starts_at,p_ends_at,p_service_name,p_employee_ids,p_room_id);
 UPDATE public.nd_pro_beta_appointments SET seat_number=p_seat, extra_seats=p_extra WHERE id=p_appointment_id;
 IF NOT FOUND THEN RAISE EXCEPTION '未能保存床位'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.nd_assign_room_seat() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
 PERFORM pg_catalog.pg_advisory_xact_lock(20261105,1001);
 IF NEW.status IN ('cancelled','no_show') THEN RETURN NEW; END IF;
    IF EXISTS (SELECT FROM public.nd_pro_beta_rooms WHERE id=NEW.room_id AND (shared_foot OR shared_beds)) THEN
      IF TG_OP='UPDATE' AND NEW.room_id IS DISTINCT FROM OLD.room_id AND NEW.seat_number IS NOT DISTINCT FROM OLD.seat_number THEN NEW.seat_number:=NULL; NEW.extra_seats:=ARRAY[]::integer[]; END IF;
      IF NEW.seat_number IS NULL THEN
        SELECT n INTO NEW.seat_number FROM public.nd_pro_beta_rooms r CROSS JOIN LATERAL generate_series(1,r.capacity) n
        WHERE r.id=NEW.room_id AND NOT EXISTS (SELECT FROM public.nd_pro_beta_appointments a WHERE a.id<>NEW.id AND a.room_id=r.id AND (a.seat_number=n OR n=ANY(a.extra_seats) OR a.seat_number IS NULL) AND a.status NOT IN ('cancelled','no_show') AND a.starts_at<NEW.ends_at AND a.ends_at>NEW.starts_at) ORDER BY n LIMIT 1;
      END IF;
      IF EXISTS(SELECT FROM unnest(NEW.extra_seats) AS n WHERE n IS NULL OR n<1 OR n>(SELECT capacity FROM public.nd_pro_beta_rooms WHERE id=NEW.room_id) OR n=NEW.seat_number)
        OR cardinality(NEW.extra_seats)<>(SELECT count(DISTINCT n) FROM unnest(NEW.extra_seats) AS n)
        OR NEW.seat_number IS NULL OR NEW.seat_number NOT BETWEEN 1 AND (SELECT capacity FROM public.nd_pro_beta_rooms WHERE id=NEW.room_id)
        OR EXISTS (SELECT FROM public.nd_pro_beta_appointments a WHERE a.id<>NEW.id AND a.room_id=NEW.room_id AND ((ARRAY[a.seat_number]||a.extra_seats) && (ARRAY[NEW.seat_number]||NEW.extra_seats) OR a.seat_number IS NULL) AND a.status NOT IN ('cancelled','no_show') AND a.starts_at<NEW.ends_at AND a.ends_at>NEW.starts_at) THEN
        RAISE EXCEPTION '所选位置已占用，请重新选择';
      END IF;
    ELSE NEW.extra_seats:=ARRAY[]::integer[]; NEW.seat_number:=NULL;
    END IF;
 RETURN NEW; END $$;
CREATE TRIGGER nd_assign_room_seat BEFORE INSERT OR UPDATE ON public.nd_pro_beta_appointments FOR EACH ROW EXECUTE FUNCTION public.nd_assign_room_seat();
