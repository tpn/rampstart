local diff = {
  ["axisDiffs"] = {
    ["a2001cdnil"] = {
      ["name"] = "Pitch",
      ["removed"] = {
        [1] = {
          ["key"] = "JOY_Y",
        },
      },
    },
    ["a2002cdnil"] = {
      ["name"] = "Roll",
      ["removed"] = {
        [1] = {
          ["key"] = "JOY_X",
        },
      },
    },
    ["a2004cdnil"] = {
      ["name"] = "Thrust",
      ["removed"] = {
        [1] = {
          ["key"] = "JOY_Z",
        },
      },
    },
    ["a2003cdnil"] = {
      ["name"] = "Rudder",
      ["added"] = {
        [1] = {
          ["key"] = "JOY_RZ",
          ["filter"] = {
            ["curvature"] = {
              [1] = 0,
            },
            ["deadzone"] = 0.02,
            ["invert"] = false,
            ["saturationX"] = 1,
            ["saturationY"] = 1,
            ["slider"] = false,
            ["hardwareDetent"] = false,
            ["hardwareDetentAB"] = 0,
            ["hardwareDetentMax"] = 0,
          },
        },
      },
    },
    ["a2085cdnil"] = {
      ["name"] = "Wheel Brake Left",
      ["added"] = {
        [1] = {
          ["key"] = "JOY_X",
          ["filter"] = {
            ["curvature"] = {
              [1] = 0,
            },
            ["deadzone"] = 0.02,
            ["invert"] = true,
            ["saturationX"] = 1,
            ["saturationY"] = 1,
            ["slider"] = true,
            ["hardwareDetent"] = false,
            ["hardwareDetentAB"] = 0,
            ["hardwareDetentMax"] = 0,
          },
        },
      },
    },
    ["a2086cdnil"] = {
      ["name"] = "Wheel Brake Right",
      ["added"] = {
        [1] = {
          ["key"] = "JOY_Y",
          ["filter"] = {
            ["curvature"] = {
              [1] = 0,
            },
            ["deadzone"] = 0.02,
            ["invert"] = true,
            ["saturationX"] = 1,
            ["saturationY"] = 1,
            ["slider"] = true,
            ["hardwareDetent"] = false,
            ["hardwareDetentAB"] = 0,
            ["hardwareDetentMax"] = 0,
          },
        },
      },
    },
  },
  ["keyDiffs"] = {
  },
}
return diff
