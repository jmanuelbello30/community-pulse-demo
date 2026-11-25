import { Injectable, inject } from '@angular/core';
import { Observable } from 'rxjs';
import { nullable, prop, readBoolean, readIsoDateTime, readLiteral, readObject, readString } from '../graphql/decode';
import { GraphqlClient, GraphqlOperation } from '../graphql/graphql-client';

export const USER_ROLES = ['resident', 'admin'] as const;
export type UserRole = (typeof USER_ROLES)[number];

export interface ActiveSanction {
  readonly startsAt: string;
  readonly endsAt: string;
}

export interface SessionUser {
  readonly id: string;
  readonly name: string;
  readonly role: UserRole;
  readonly communityName: string;
  readonly activeSanction: ActiveSanction | null;
}

export interface SignInResult {
  readonly token: string;
  readonly expiresAt: string;
  readonly user: SessionUser;
}

const USER_FIELDS = 'id name role building { name } activeSanction { startsAt endsAt }';

const SIGN_IN: GraphqlOperation = {
  name: 'SignIn',
  query: `mutation SignIn($email: String!, $password: String!) {
  signIn(email: $email, password: $password) { token expiresAt user { ${USER_FIELDS} } }
}`,
};

const ME: GraphqlOperation = {
  name: 'Me',
  query: `query Me { me { ${USER_FIELDS} } }`,
};

const SIGN_OUT: GraphqlOperation = {
  name: 'SignOut',
  query: 'mutation SignOut { signOut { success } }',
};

function decodeUser(value: unknown, path: string): SessionUser {
  const user = readObject(value, path);
  const building = readObject(user['building'], `${path}.building`);
  return {
    id: prop(user, 'id', path, readString),
    name: prop(user, 'name', path, readString),
    role: readLiteral(user['role'], `${path}.role`, USER_ROLES),
    communityName: prop(building, 'name', `${path}.building`, readString),
    activeSanction: prop(user, 'activeSanction', path, nullable((value, path) => {
      const sanction = readObject(value, path);
      return {
        startsAt: prop(sanction, 'startsAt', path, readIsoDateTime),
        endsAt: prop(sanction, 'endsAt', path, readIsoDateTime),
      };
    })),
  };
}

@Injectable({ providedIn: 'root' })
export class AuthApi {
  private readonly client = inject(GraphqlClient);

  signIn(email: string, password: string): Observable<SignInResult> {
    return this.client.execute(
      SIGN_IN,
      { email, password },
      (data, path) => {
        const payload = readObject(readObject(data, path)['signIn'], `${path}.signIn`);
        return {
          token: prop(payload, 'token', `${path}.signIn`, readString),
          expiresAt: prop(payload, 'expiresAt', `${path}.signIn`, readIsoDateTime),
          user: prop(payload, 'user', `${path}.signIn`, decodeUser),
        };
      },
      { auth: 'public' },
    );
  }

  me(): Observable<SessionUser> {
    return this.client.execute(ME, {}, (data, path) =>
      prop(readObject(data, path), 'me', path, decodeUser),
    );
  }

  /** Revokes the session that owns `token`, regardless of what the app holds now. */
  signOut(token: string): Observable<boolean> {
    return this.client.execute(
      SIGN_OUT,
      {},
      (data, path) => {
        const payload = readObject(readObject(data, path)['signOut'], `${path}.signOut`);
        return prop(payload, 'success', `${path}.signOut`, readBoolean);
      },
      { auth: { token }, dropStale: false },
    );
  }
}
