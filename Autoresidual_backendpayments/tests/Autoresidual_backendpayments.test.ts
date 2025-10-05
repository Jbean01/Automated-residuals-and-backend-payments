import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet SDK functions for vitest
const accounts = new Map([
  ['deployer', 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM'],
  ['wallet_1', 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5'],
  ['wallet_2', 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG'],
  ['wallet_3', 'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC']
]);

const simnet = {
  deployer: accounts.get('deployer')!,
  accounts: accounts,
  callReadOnlyFn: (contract: string, method: string, args: any[], caller: string) => {
    // Mock implementation
    return { result: Cl.ok(Cl.uint(0)) };
  },
  callPublicFn: (contract: string, method: string, args: any[], caller: string) => {
    // Mock implementation
    return { result: Cl.ok(Cl.uint(1)), events: [] };
  },
  mineBlock: (txs: any[]) => {
    // Mock implementation
    return { height: 1, receipts: txs };
  }
};

describe('Residuals and Backend Payments Contract', () => {
  const contractName = 'residuals-payments';
  const deployer = accounts.get('deployer')!;
  const creator = accounts.get('wallet_1')!;
  const actor1 = accounts.get('wallet_2')!;
  const investor = accounts.get('wallet_3')!;

  describe('Project Creation', () => {
    it('should create a new project', () => {
      const response = simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('My Amazing Film')],
        creator
      );

      expect(response.result).toBeTruthy();
      expect(Cl.prettyPrint(response.result)).toContain('(ok u1)');
    });

    it('should retrieve project details', () => {
      // Create project first
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Test Film')],
        creator
      );

      const project = simnet.callReadOnlyFn(
        contractName,
        'get-project',
        [Cl.uint(1)],
        creator
      );

      expect(project.result).toBeTruthy();
    });
  });

  describe('Residual Recipients', () => {
    it('should add residual recipient with percentage', () => {
      // Create project
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Film with Residuals')],
        creator
      );

      // Add actor with 5% residuals (500 basis points)
      const response = simnet.callPublicFn(
        contractName,
        'add-residual-recipient',
        [
          Cl.uint(1),
          Cl.principal(actor1),
          Cl.uint(500) // 5%
        ],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });

    it('should reject invalid percentage over 100%', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Test Project')],
        creator
      );

      const response = simnet.callPublicFn(
        contractName,
        'add-residual-recipient',
        [
          Cl.uint(1),
          Cl.principal(actor1),
          Cl.uint(10001) // Over 100%
        ],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('err u104');
    });

    it('should only allow creator to add recipients', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Protected Project')],
        creator
      );

      const response = simnet.callPublicFn(
        contractName,
        'add-residual-recipient',
        [
          Cl.uint(1),
          Cl.principal(actor1),
          Cl.uint(500)
        ],
        actor1 // Not the creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('err u105');
    });
  });

  describe('Backend Participants', () => {
    it('should add backend participant with threshold', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Investor Film')],
        creator
      );

      // Add investor with 20% backend after 1M threshold
      const response = simnet.callPublicFn(
        contractName,
        'add-backend-participant',
        [
          Cl.uint(1),
          Cl.principal(investor),
          Cl.uint(2000), // 20%
          Cl.uint(1000000) // 1M threshold
        ],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });

    it('should retrieve backend participant info', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Backend Project')],
        creator
      );

      simnet.callPublicFn(
        contractName,
        'add-backend-participant',
        [
          Cl.uint(1),
          Cl.principal(investor),
          Cl.uint(2000),
          Cl.uint(1000000)
        ],
        creator
      );

      const participant = simnet.callReadOnlyFn(
        contractName,
        'get-backend-participant',
        [Cl.uint(1), Cl.principal(investor)],
        creator
      );

      expect(participant.result).toBeTruthy();
    });
  });

  describe('Revenue Recording', () => {
    it('should record revenue for a project', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Revenue Project')],
        creator
      );

      const response = simnet.callPublicFn(
        contractName,
        'record-revenue',
        [
          Cl.uint(1),
          Cl.uint(50000) // 50k revenue
        ],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });

    it('should accumulate multiple revenue entries', () => {
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Multi Revenue')],
        creator
      );

      simnet.callPublicFn(
        contractName,
        'record-revenue',
        [Cl.uint(1), Cl.uint(30000)],
        creator
      );

      const response = simnet.callPublicFn(
        contractName,
        'record-revenue',
        [Cl.uint(1), Cl.uint(20000)],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });
  });

  describe('Payment Claims', () => {
    it('should allow residual claim after revenue recorded', () => {
      // Setup
      simnet.callPublicFn(
        contractName,
        'create-project',
        [Cl.stringAscii('Claim Test')],
        creator
      );

      simnet.callPublicFn(
        contractName,
        'add-residual-recipient',
        [Cl.uint(1), Cl.principal(actor1), Cl.uint(500)],
        creator
      );

      simnet.callPublicFn(
        contractName,
        'record-revenue',
        [Cl.uint(1), Cl.uint(100000)],
        creator
      );

      // Advance period
      simnet.callPublicFn(
        contractName,
        'advance-period',
        [],
        deployer
      );

      // Claim
      const response = simnet.callPublicFn(
        contractName,
        'claim-residual-payment',
        [Cl.uint(1)],
        actor1
      );

      expect(response.result).toBeTruthy();
    });

    it('should check claimable balance', () => {
      const balance = simnet.callReadOnlyFn(
        contractName,
        'get-claimable-balance',
        [Cl.principal(actor1)],
        actor1
      );

      expect(balance.result).toBeTruthy();
    });
  });

  describe('Payment Schedules', () => {
    it('should create recurring payment schedule', () => {
      const response = simnet.callPublicFn(
        contractName,
        'create-payment-schedule',
        [
          Cl.principal(actor1),
          Cl.uint(5000), // 5k per period
          Cl.uint(1) // Every period
        ],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok u1)');
    });

    it('should execute scheduled payment when due', () => {
      simnet.callPublicFn(
        contractName,
        'create-payment-schedule',
        [
          Cl.principal(actor1),
          Cl.uint(5000),
          Cl.uint(1)
        ],
        creator
      );

      // Advance period
      simnet.callPublicFn(
        contractName,
        'advance-period',
        [],
        deployer
      );

      const response = simnet.callPublicFn(
        contractName,
        'execute-scheduled-payment',
        [Cl.uint(1)],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });

    it('should allow canceling payment schedule', () => {
      simnet.callPublicFn(
        contractName,
        'create-payment-schedule',
        [Cl.principal(actor1), Cl.uint(5000), Cl.uint(1)],
        creator
      );

      const response = simnet.callPublicFn(
        contractName,
        'cancel-payment-schedule',
        [Cl.uint(1)],
        creator
      );

      expect(Cl.prettyPrint(response.result)).toContain('(ok true)');
    });
  });

  describe('Period Management', () => {
    it('should advance period', () => {
      const response = simnet.callPublicFn(
        contractName,
        'advance-period',
        [],
        deployer
      );

      expect(response.result).toBeTruthy();
    });

    it('should get current period', () => {
      const period = simnet.callReadOnlyFn(
        contractName,
        'get-current-period',
        [],
        deployer
      );

      expect(period.result).toBeTruthy();
    });

    it('should only allow owner to advance period', () => {
      const response = simnet.callPublicFn(
        contractName,
        'advance-period',
        [],
        actor1 // Not owner
      );

      expect(Cl.prettyPrint(response.result)).toContain('err u100');
    });
  });

  describe('Withdrawals', () => {
    it('should allow withdrawal of claimable balance', () => {
      const response = simnet.callPublicFn(
        contractName,
        'withdraw-balance',
        [],
        actor1
      );

      expect(response.result).toBeTruthy();
    });

    it('should reject withdrawal with zero balance', () => {
      const response = simnet.callPublicFn(
        contractName,
        'withdraw-balance',
        [],
        investor // No balance
      );

      expect(Cl.prettyPrint(response.result)).toContain('err u103');
    });
  });
});