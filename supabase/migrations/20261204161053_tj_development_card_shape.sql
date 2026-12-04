-- Reject incomplete direct-RPC payloads as well as malformed signed-card inputs.
-- Unknown facts remain explicit null/Unknown values in an otherwise typed card.
alter table tj_development.journal_entries add constraint tj_dev_complete_card_shape check (
 product_fields ?& array['status','asset_class','direction','setup_type','user_note_raw','user_note_simple','ai_note_simple','targets','drawing','image_refs','tags']
 and product_fields->>'status' is not null
 and product_fields->>'asset_class' is not null
 and product_fields->>'direction' is not null
 and product_fields->>'setup_type' is not null
 and jsonb_typeof(product_fields->'user_note_raw')='string'
 and jsonb_typeof(product_fields->'targets')='array'
 and jsonb_typeof(product_fields->'drawing')='object'
 and jsonb_typeof(product_fields->'image_refs')='array'
 and jsonb_typeof(product_fields->'tags')='array'
);
alter table tj_development.journal_strategies add constraint tj_dev_strategy_name_present check(length(trim(name)) between 1 and 200);
