#include <stdint.h>

typedef struct Agent {
  float x;
  float v;
} Agent;

void env_step_aos(Agent *agents, int32_t n, float dt) {
  for (int32_t i = 0; i < n; i++) {
    agents[i].x += agents[i].v * dt;
  }
}
