// Optional strategy templates. A template is a starting structure for a
// conversation, not a validated edge. ChatGPT should confirm every parameter
// with the user before creating a draft from it.
//
// Keep identical in both shared/ directories (checked by tests).

export const TEMPLATES = {
  mtf_trendlines: {
    name: 'MTF Trendlines',
    status_note: 'Research hypothesis, not a validated profitable strategy. Confirm every parameter with the user.',
    rules: {
      timeframes: { context: ['1d', '4h'], structure: ['1h'], setup: ['1h', '15m'], execution: ['3m'], confirmation: ['5m', '1m'] },
      setup_classes: ['trendline_bounce', 'trendline_rejection', 'breakout', 'breakout_retest', 'failed_breakout', 'trendline_collision',
        'support_resistance_flip', 'liquidity_sweep', 'structural_reversal', 'compression_breakout', 'trend_continuation', 'countertrend_reaction'],
      defaults: { target_r: 2, stop_method: 'structural_invalidation_plus_optional_atr_buffer',
        atr: { timeframe: '15m', period: 14, multiplier: 0.5, mode: 'current' } },
      rules: [
        { id: 'context_alignment', category: 'context', text: 'Daily and 4H market structure define the directional context.', required: true, kind: 'discretionary', definition_status: 'ambiguous' },
        { id: 'structure_levels', category: 'setup', text: '1H trendlines and significant price levels define the structure.', required: true, kind: 'discretionary', definition_status: 'agreed' },
        { id: 'setup_interaction', category: 'setup', text: 'Setup is a 15M or 1H trendline interaction from the listed setup classes.', required: true, kind: 'discretionary', definition_status: 'agreed' },
        { id: 'execution_trigger', category: 'entry', text: 'Execute on the 3M chart; 5M/1M only for optional confirmation or refinement.', required: true, kind: 'discretionary', definition_status: 'ambiguous' },
        { id: 'structural_stop', category: 'stop', text: 'Stop beyond the structural invalidation point.', required: true, kind: 'quantitative', definition_status: 'ambiguous' },
        { id: 'atr_buffer', category: 'stop', text: 'Optional ATR volatility buffer beyond the structural stop, measured with information available at the decision time.', required: false, kind: 'quantitative', definition_status: 'ambiguous',
          parameters: { candidates: ['none', 0.25, 0.5, 0.75, 1, 1.5], atr_modes: ['current', 'highest_lookback'] } },
        { id: 'fixed_target', category: 'target', text: 'Fixed R-multiple target (default 2R).', required: true, kind: 'quantitative', definition_status: 'agreed', parameters: { candidates_r: [1, 2, 3, 4, 5] } },
      ],
      checklist: ['Daily/4H context noted', '1H structure marked', 'Trendline origin timeframe labelled', 'Setup class chosen', '3M trigger seen', 'Stop at invalidation (+ATR buffer?)', 'Target R set', 'Risk sized'],
      research_hypotheses: [
        'Trendline timeframe, age, touches and slope relate to outcome.',
        'An ATR buffer reduces premature stop-outs without destroying expectancy.',
        'Lower fixed targets (2R) may outperform higher targets after frequency is considered.',
      ],
    },
    questions_to_resolve: [
      'Which structure counts as daily/4H context alignment?',
      'What exactly is the 3M trigger (close beyond, engulfing, retest hold)?',
      'Where is the structural stop placed (swing, trendline, level)?',
      'Which ATR: current 15M ATR(14) or the highest reading over a lookback? Which multiplier?',
    ],
    research_variables: ['trendline_timeframe', 'trendline_age', 'touches', 'slope', 'distance_to_competing_structure', 'confirmation_type',
      'market_structure', 'momentum', 'atr', 'session', 'instrument', 'execution_timeframe', 'initial_risk', 'target_distance'],
  },
};
