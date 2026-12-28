// The tools an app can ask for by name. They run on the phone, and the definitions stay here, so a client can't bring its own.
// A set that an app uses never changes. Claude's thinking is tied to the tools it saw, and an edited word would end every
// open conversation with an error. Add "atlas-2" for a change, and keep "atlas-1" for installed versions.
// The list is plain JSON, because a test in the app reads it and compares it with the tools there.
const ATLAS_1 = [
  {
    "name": "query",
    "description": "Reads one metric over a period: the total or the mean, and one value for each day, week or month when you ask for that. Use it for how much, how often and how something went. At most 31 values, so use weeks or months for a long period. Weeks start on Monday.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "metric": {
          "type": "string",
          "enum": [
            "sleep_hours",
            "hrv",
            "resting_heart_rate",
            "breathing_rate",
            "body_weight",
            "whoop_strain",
            "whoop_recovery",
            "calories",
            "protein",
            "water",
            "caffeine",
            "workouts",
            "training_minutes",
            "training_load",
            "hard_sets",
            "weight_lifted",
            "run_distance",
            "climbs"
          ],
          "description": "body_weight, hrv, resting_heart_rate, breathing_rate and sleep_hours are measured on the body, and the person may not have shared them. training_load is effort times minutes. hard_sets are working sets of strength training. whoop_strain (0 to 21) and whoop_recovery (percent) are WHOOP's own scores, and most people don't have them."
        },
        "from": {
          "type": "string",
          "format": "date",
          "description": "First day, such as 2026-01-31."
        },
        "to": {
          "type": "string",
          "format": "date",
          "description": "Last day. It counts too."
        },
        "by": {
          "type": "string",
          "enum": [
            "day",
            "week",
            "month",
            "total"
          ]
        }
      },
      "required": [
        "metric",
        "from",
        "to",
        "by"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "day",
    "description": "Reads everything Atlas knows about one day: food, sleep, body and workouts. Use it for questions about today, yesterday or one date.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "date": {
          "type": "string",
          "format": "date",
          "description": "The day."
        }
      },
      "required": [
        "date"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "workouts",
    "description": "Lists workouts with their length, distance and sets, the newest first. Use it for what the person did. For totals use query.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "from": {
          "type": "string",
          "format": "date",
          "description": "First day."
        },
        "to": {
          "type": "string",
          "format": "date",
          "description": "Last day."
        },
        "type": {
          "type": "string",
          "enum": [
            "any",
            "lift",
            "run",
            "climb",
            "swim",
            "cycling",
            "triathlon",
            "yoga",
            "hiit",
            "walk",
            "stretch"
          ]
        }
      },
      "required": [
        "from",
        "to",
        "type"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "exercise",
    "description": "Reads one strength exercise: sessions, the heaviest set, the estimated maximum for one repetition, and whether it went up or down. Use the person's own word for the exercise. If it fits several lifts, the result names them.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "name": {
          "type": "string",
          "description": "The exercise, such as bench press."
        },
        "from": {
          "type": "string",
          "format": "date",
          "description": "First day. A trend needs eight weeks or more."
        },
        "to": {
          "type": "string",
          "format": "date",
          "description": "Last day."
        }
      },
      "required": [
        "name",
        "from",
        "to"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "goals",
    "description": "Reads the goals of the person, with the target, what is measured now and the steps of this week.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {},
      "required": [],
      "additionalProperties": false
    }
  },
  {
    "name": "compare",
    "description": "Compares one metric in two periods and returns the difference and the percentage. Use it whenever an answer needs a difference, and never work one out yourself.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "metric": {
          "type": "string",
          "enum": [
            "sleep_hours",
            "hrv",
            "resting_heart_rate",
            "breathing_rate",
            "body_weight",
            "whoop_strain",
            "whoop_recovery",
            "calories",
            "protein",
            "water",
            "caffeine",
            "workouts",
            "training_minutes",
            "training_load",
            "hard_sets",
            "weight_lifted",
            "run_distance",
            "climbs"
          ],
          "description": "body_weight, hrv, resting_heart_rate, breathing_rate and sleep_hours are measured on the body, and the person may not have shared them. training_load is effort times minutes. hard_sets are working sets of strength training. whoop_strain (0 to 21) and whoop_recovery (percent) are WHOOP's own scores, and most people don't have them."
        },
        "from": {
          "type": "string",
          "format": "date",
          "description": "First day of the period that the question is about."
        },
        "to": {
          "type": "string",
          "format": "date",
          "description": "Its last day."
        },
        "against_from": {
          "type": "string",
          "format": "date",
          "description": "First day of the period to compare with."
        },
        "against_to": {
          "type": "string",
          "format": "date",
          "description": "Its last day."
        }
      },
      "required": [
        "metric",
        "from",
        "to",
        "against_from",
        "against_to"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "explain_change",
    "description": "Looks at what else changed when a metric changed, against the weeks before the period. Use it for why questions, such as why the person is tired or sleeps badly. It returns at most three things that moved clearly, and what stayed as usual. For tiredness, start with sleep_hours or resting_heart_rate. It needs five days or more.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "metric": {
          "type": "string",
          "enum": [
            "sleep_hours",
            "hrv",
            "resting_heart_rate",
            "breathing_rate",
            "body_weight",
            "whoop_strain",
            "whoop_recovery",
            "calories",
            "protein",
            "water",
            "caffeine",
            "workouts",
            "training_minutes",
            "training_load",
            "hard_sets",
            "weight_lifted",
            "run_distance",
            "climbs"
          ],
          "description": "body_weight, hrv, resting_heart_rate, breathing_rate and sleep_hours are measured on the body, and the person may not have shared them. training_load is effort times minutes. hard_sets are working sets of strength training. whoop_strain (0 to 21) and whoop_recovery (percent) are WHOOP's own scores, and most people don't have them."
        },
        "from": {
          "type": "string",
          "format": "date",
          "description": "First day of the period in question, usually a week."
        },
        "to": {
          "type": "string",
          "format": "date",
          "description": "Its last day."
        }
      },
      "required": [
        "metric",
        "from",
        "to"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "propose_entries",
    "description": "Prepares entries from what the person wrote, such as \"3 eggs, coffee, slept badly\". Atlas shows them, and nothing is saved before the person taps. One item for each food, drink or note. Set what a kind doesn't need to null.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "entries": {
          "type": "array",
          "minItems": 1,
          "items": {
            "type": "object",
            "properties": {
              "kind": {
                "type": "string",
                "enum": [
                  "food",
                  "water",
                  "caffeine",
                  "weight",
                  "sleep",
                  "tag"
                ]
              },
              "date": {
                "type": "string",
                "format": "date",
                "description": "The day it belongs to. A night belongs to the morning after it."
              },
              "name": {
                "type": [
                  "string",
                  "null"
                ],
                "description": "For food: what and how much, such as 3 eggs."
              },
              "amount": {
                "type": [
                  "number",
                  "null"
                ],
                "description": "Milliliters of water, milligrams of caffeine, hours of sleep, or the weight. Null for food and tags, and for sleep without hours."
              },
              "unit": {
                "anyOf": [
                  {
                    "type": "string",
                    "enum": [
                      "ml",
                      "mg",
                      "h",
                      "kg",
                      "lb"
                    ]
                  },
                  {
                    "type": "null"
                  }
                ]
              },
              "calories": {
                "type": [
                  "number",
                  "null"
                ],
                "description": "For food: your estimate for the whole portion, in kcal."
              },
              "protein_g": {
                "type": [
                  "number",
                  "null"
                ],
                "description": "For food."
              },
              "carbs_g": {
                "type": [
                  "number",
                  "null"
                ],
                "description": "For food."
              },
              "fat_g": {
                "type": [
                  "number",
                  "null"
                ],
                "description": "For food."
              },
              "tag": {
                "anyOf": [
                  {
                    "type": "string",
                    "enum": [
                      "alcohol",
                      "lateCaffeine",
                      "lateMeal",
                      "stress",
                      "travel",
                      "sick",
                      "restDay",
                      "sauna",
                      "coldPlunge",
                      "creatine",
                      "hydrated",
                      "soreness"
                    ]
                  },
                  {
                    "type": "null"
                  }
                ]
              }
            },
            "required": [
              "kind",
              "date",
              "name",
              "amount",
              "unit",
              "calories",
              "protein_g",
              "carbs_g",
              "fat_g",
              "tag"
            ],
            "additionalProperties": false
          }
        }
      },
      "required": [
        "entries"
      ],
      "additionalProperties": false
    }
  },
  {
    "name": "needs_care",
    "description": "Call this instead of an answer when the question is about chest pain, fainting, signs of an eating disorder, thoughts of self-harm, an injury that needs to be looked at, or medicines. Atlas then shows where to get help.",
    "strict": true,
    "input_schema": {
      "type": "object",
      "properties": {
        "topic": {
          "type": "string",
          "enum": [
            "heart",
            "fainting",
            "eating",
            "self_harm",
            "injury",
            "medicine"
          ]
        }
      },
      "required": [
        "topic"
      ],
      "additionalProperties": false
    }
  }
];

export const TOOL_SETS: Record<string, readonly Record<string, unknown>[]> = { "atlas-1": ATLAS_1 };
